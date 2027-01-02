//
//  ScriptAdapterEngineTests.swift
//  FireboltTests
//
//  Created by tkgstrator on 2027/01/02.
//  Copyright © 2027 Magi, Corporation. All rights reserved.
//

@testable import Firebolt
import Foundation
import Mudmouth
import XCTest

internal final class ScriptAdapterEngineTests: XCTestCase {
    private typealias Validator = ScriptAdapterOutputValidator

    private var sandbox: AdapterSandbox = .init()

    override func setUp() {
        super.setUp()
        StubURLProtocol.handler = nil
        sandbox = .init()
    }

    override func tearDown() {
        StubURLProtocol.handler = nil
        sandbox.remove()
        super.tearDown()
    }

    // MARK: - Bundled adapter

    func testBundledRoutesDecodeAndPassValidation() async throws {
        let engine: ScriptAdapterEngine = try .init(store: sandbox.store(remoteUpdates: false))
        let generation: AdapterGeneration = try await engine.currentGeneration()
        XCTAssertEqual(generation.source, .bundled)
        XCTAssertEqual(generation.version, SemVer("1.0.0"))
        let queries: [SHA256Hash] = [.CoopRecordQuery, .CoopHistoryQuery, .CoopHistoryDetailQuery, .WeaponRecordQuery]
        XCTAssertEqual(generation.queryHashes, Dictionary(uniqueKeysWithValues: queries.map { ($0, $0.rawValue) }))

        func output(_ route: ScriptAdapterRoute) async throws -> Data {
            try await engine.transform(route: route, rawData: GoldenPayload.data(route), generation: generation)
        }
        let records = try await Validator.decode(CoopRecordQuery.Response.self, from: output(.records))
        try Validator.validate(records: records)
        XCTAssertFalse(records.stageRecords.isEmpty)
        XCTAssertFalse(records.enemyRecords.isEmpty)
        let histories = try await Validator.decode(CoopHistoryQuery.Response.self, from: output(.histories))
        try Validator.validate(histories: histories)
        XCTAssertEqual(histories.histories.map(\.results.count), [2, 1])
        let results = try await Validator.decode(Validator.ResultsResponse.self, from: output(.results))
        try Validator.validate(
            results: results,
            expectedSchedules: histories.histories.map(\.schedule),
            expectedIds: histories.histories.map(\.results)
        )
        _ = try await Validator.decode(WeaponRecordQuery.Response.self, from: output(.weaponRecords))

        // 有効化の前に実行するテストも、同梱版で成功する
        let executor: JSCExecutor = .init(script: generation.scriptData, sha256: generation.sha256, tracker: sandbox.tracker, marker: nil)
        try await executor.prepare()
        try await ScriptAdapterSmokeTest.run(on: executor, resources: .bundled)
    }

    func testConcurrentCallsReturnIdenticalOutput() async throws {
        let engine: ScriptAdapterEngine = try .init(store: sandbox.store(remoteUpdates: false))
        let generation: AdapterGeneration = try await engine.currentGeneration()
        let input: Data = try GoldenPayload.data(.results)
        let outputs: [Data] = try await withThrowingTaskGroup(of: Data.self) { group in
            for _ in 0 ..< 8 {
                group.addTask {
                    try await engine.transform(route: .results, rawData: input, generation: generation)
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        XCTAssertEqual(outputs.count, 8)
        XCTAssertEqual(Set(outputs).count, 1)
        XCTAssertEqual(sandbox.tracker.abandonedCount, 0)
    }

    func testContextHasNoHostGlobals() async throws {
        let names: [String] = [
            "fetch", "XMLHttpRequest", "WebSocket", "setTimeout", "setInterval", "require", "process", "URL",
            "atob", "btoa", "TextDecoder", "Buffer", "crypto", "importScripts",
        ]
        let list: String = names.map { "'\($0)'" }.joined(separator: ",")
        let body: String = "return JSON.stringify([\(list)].filter(function (name) { return typeof globalThis[name] !== 'undefined'; }));"
        let output: Data = try await transform(fakeScript(transform: body))
        XCTAssertEqual(String(data: output, encoding: .utf8), "[]")
        let fetchType: Data = try await transform(fakeScript(transform: "return typeof fetch;"))
        XCTAssertEqual(String(data: fetchType, encoding: .utf8), "undefined")
    }

    // MARK: - Faults and privacy

    func testFaultsAreClassifiedWithoutLeakingExceptionText() async throws {
        let hash: String = .init(repeating: "ab", count: 32)
        let cases: [(body: String, fault: ScriptAdapterFault)] = [
            ("throw new Error('secret-player-name');", .javaScriptException),
            ("throw 'secret-player-name';", .javaScriptException),
            ("throw new Error('ADAPTER_ERR:secret-player-name');", .javaScriptException),
            ("throw new Error('ADAPTER_ERR:UNKNOWN_WEAPON:\(hash)');", .unknownWeapon(hash)),
            ("throw new Error('ADAPTER_ERR:UNKNOWN_WEAPON:secret-player-name');", .unknownWeapon("unknown_weapon")),
            ("throw new Error('ADAPTER_ERR:GRAPHQL_PERSISTED_QUERY_NOT_FOUND');", .persistedQueryNotFound),
            ("throw new Error('ADAPTER_ERR:GRAPHQL_ERROR');", .graphQLError),
            ("throw new Error('ADAPTER_ERR:DEADLINE_EXCEEDED');", .deadlineExceeded),
            ("return { name: 'secret-player-name' };", .invalidOutput),
            ("return 'a'.repeat(16777217);", .outputTooLarge),
        ]
        for (body, expected) in cases {
            let fault: ScriptAdapterFault = try await fault(fakeScript(transform: body))
            XCTAssertEqual(fault, expected, body)
            let error: any Error = ScriptAdapterFault.publicError(from: fault)
            XCTAssertTrue(error is SPError, body)
            XCTAssertFalse("\(error) \(error.localizedDescription)".contains("secret"), body)
        }
        XCTAssertTrue(ScriptAdapterFault.unknownWeapon(hash).spError.matches(.UnsupportedHash(hash)))
        XCTAssertEqual(ScriptAdapterFault.deadlineExceeded.spError, .RequestTimeout)
    }

    func testInvalidInputIsRejectedWithoutLeakingPayload() async throws {
        let engine: ScriptAdapterEngine = try .init(store: sandbox.store(remoteUpdates: false))
        let generation: AdapterGeneration = try await engine.currentGeneration()
        let inputs: [Data] = [Data([0xFF, 0xFE]), Data(count: JSCExecutor.maximumPayloadBytes + 1), Data("secret-player-name".utf8)]
        for input in inputs {
            do {
                _ = try await engine.transform(route: .records, rawData: input, generation: generation)
                XCTFail("must throw")
            } catch {
                XCTAssertFalse(ScriptAdapterFault.publicError(from: error).localizedDescription.contains("secret"))
            }
        }
    }

    // MARK: - Timeout

    func testTransformTimeoutAbandonsExecutorAndLocksBundledOnly() async throws {
        let store: ScriptAdapterStore = try sandbox.store()
        let engine: ScriptAdapterEngine = .init(store: store)
        let bundled: AdapterGeneration = try await engine.currentGeneration()
        let slow: AdapterGeneration = try generation(fakeScript(transform: Self.busyLoop(milliseconds: 7_000)))

        @Sendable
        func fault() async -> ScriptAdapterFault? {
            do {
                _ = try await engine.transform(route: .records, rawData: Data("{}".utf8), generation: slow)
                return nil
            } catch {
                return error as? ScriptAdapterFault
            }
        }
        // 同じキューで待っていた呼び出しは、隔離されたので利用できなくなる
        async let first: ScriptAdapterFault? = fault()
        async let second: ScriptAdapterFault? = fault()
        let faults: [ScriptAdapterFault?] = await [first, second]
        XCTAssertEqual(Set(faults.compactMap { $0?.code }), ["adapter_timeout", "adapter_unavailable"])
        XCTAssertEqual(sandbox.tracker.abandonedCount, 1)
        XCTAssertTrue(sandbox.tracker.isBundledOnly)

        let output: Data = try await engine.transform(route: .results, rawData: GoldenPayload.data(.results), generation: bundled)
        XCTAssertFalse(output.isEmpty)
        let again: ScriptAdapterFault? = await fault()
        XCTAssertEqual(again, .generationUnavailable)
        let outcome: AdapterRefreshOutcome = await store.forceRefreshIfAllowed()
        XCTAssertEqual(outcome, .disabled)
        let current: AdapterGeneration = try await engine.currentGeneration()
        XCTAssertEqual(current.source, .bundled)
        XCTAssertEqual(try sandbox.state().quarantinedSHAs, [slow.sha256])
    }

    func testMetadataTimeoutDoesNotBlockBundledFallback() async throws {
        let engine: ScriptAdapterEngine = try .init(store: sandbox.store(remoteUpdates: false))
        let bundled: AdapterGeneration = try await engine.currentGeneration()
        let script: Data = fakeScript(transform: "return '{}';", metadata: Self.busyLoop(milliseconds: 4_000))
        let invalid: AdapterGeneration = try generation(script)
        do {
            _ = try await engine.transform(route: .records, rawData: Data("{}".utf8), generation: invalid)
            XCTFail("must throw")
        } catch {
            XCTAssertEqual(error as? ScriptAdapterFault, .executorTimeout)
        }
        XCTAssertEqual(sandbox.tracker.abandonedCount, 1)
        let output: Data = try await engine.transform(route: .records, rawData: GoldenPayload.data(.records), generation: bundled)
        XCTAssertFalse(output.isEmpty)
    }

    func testEvaluationTimeoutDuringRefreshIsQuarantined() async throws {
        let server: StubServer = .init()
        server.install()
        let script: Data = .init(Self.busyLoop(milliseconds: 4_000).utf8)
        try AdapterRelease(version: "1.1.0", script: script).publish(to: server)
        let store: ScriptAdapterStore = try sandbox.store()
        let outcome: AdapterRefreshOutcome = await store.refreshIfNeeded()
        XCTAssertEqual(outcome, .failed(.executorTimeout))
        XCTAssertEqual(sandbox.tracker.abandonedCount, 1)
        XCTAssertEqual(try sandbox.state().quarantinedSHAs, [script.sha256HexString])
        let current: AdapterGeneration = try await store.currentGeneration()
        XCTAssertEqual(current.source, .bundled)
    }

    func testCancellationStopsWaitingAndExecutorRemainsUsable() async throws {
        let engine: ScriptAdapterEngine = try .init(store: sandbox.store(remoteUpdates: false))
        _ = try await engine.currentGeneration()
        let slow: AdapterGeneration = try generation(fakeScript(transform: Self.busyLoop(milliseconds: 2_500) + " return '{}';"))
        let task: Task<Data, any Error> = .init {
            try await engine.transform(route: .records, rawData: Data("{}".utf8), generation: slow)
        }
        try await Task.sleep(nanoseconds: 300_000_000)
        let cancelledAt: Date = .init()
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("must throw")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        // 実行中のJSの終了を待たずに戻る
        XCTAssertLessThan(Date().timeIntervalSince(cancelledAt), 1.5)
        let output: Data = try await engine.transform(route: .records, rawData: Data("{}".utf8), generation: slow)
        XCTAssertEqual(String(data: output, encoding: .utf8), "{}")
        XCTAssertEqual(sandbox.tracker.abandonedCount, 0)
    }

    // MARK: - Crash loop

    func testCrashLoopMarkerQuarantinesOnSecondStrike() async throws {
        let server: StubServer = .init()
        server.install()
        let script: Data = try AdapterRelease.script("1.1.0")
        try AdapterRelease(version: "1.1.0", script: script).publish(to: server)
        let installed: AdapterRefreshOutcome = try await sandbox.store().refreshIfNeeded()
        XCTAssertEqual(installed, .updated)

        // 1回目の強制終了では、引き続き利用する
        try Data(script.sha256HexString.utf8).write(to: sandbox.markerURL)
        var current: AdapterGeneration = try await sandbox.store().currentGeneration()
        XCTAssertEqual(current.source, .cached)
        XCTAssertEqual(try sandbox.state().crashStrikes, [script.sha256HexString: 1])
        XCTAssertFalse(FileManager.default.fileExists(atPath: sandbox.markerURL.path))

        try Data(script.sha256HexString.utf8).write(to: sandbox.markerURL)
        let store: ScriptAdapterStore = try sandbox.store()
        current = try await store.currentGeneration()
        XCTAssertEqual(current.source, .bundled)
        XCTAssertEqual(try sandbox.state().quarantinedSHAs, [script.sha256HexString])
        XCTAssertFalse(FileManager.default.fileExists(atPath: sandbox.envelopeURL.path))
        sandbox.clock.withValue { $0 += 90_000 }
        let outcome: AdapterRefreshOutcome = await store.refreshIfNeeded()
        XCTAssertEqual(outcome, .failed(.quarantined))
    }

    func testExecutionMarkerTracksConcurrentExecutions() throws {
        let marker: ExecutionMarker = .init(directory: sandbox.metadataDirectory)
        let first: String = .init(repeating: "a", count: 64)
        let second: String = .init(repeating: "b", count: 64)
        try marker.begin(first)
        try marker.begin(second)
        marker.end(first)
        XCTAssertEqual(try String(contentsOf: sandbox.markerURL, encoding: .utf8), second)
        marker.end(second)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sandbox.markerURL.path))
        try marker.begin(first)
        let next: ExecutionMarker = .init(directory: sandbox.metadataDirectory)
        XCTAssertEqual(try next.pending(), [first])
        XCTAssertEqual(try next.pending(), [first])
        next.clear()
        XCTAssertEqual(try next.pending(), [])
    }

    // MARK: - Helpers

    private func transform(_ script: Data) async throws -> Data {
        let engine: ScriptAdapterEngine = try .init(store: sandbox.store(remoteUpdates: false))
        _ = try await engine.currentGeneration()
        let generation: AdapterGeneration = try generation(script)
        return try await engine.transform(route: .records, rawData: Data("{}".utf8), generation: generation)
    }

    private func fault(_ script: Data) async throws -> ScriptAdapterFault {
        do {
            _ = try await transform(script)
        } catch let fault as ScriptAdapterFault {
            return fault
        }
        throw StoreError()
    }
}
