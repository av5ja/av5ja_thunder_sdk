//
//  ScriptAdapterExecutionTests.swift
//  FireboltTests
//
//  Created by tkgstrator on 2027/01/02.
//  Copyright © 2027 Magi, Corporation. All rights reserved.
//

@testable import Firebolt
import Foundation
import Mudmouth
import XCTest

internal final class ScriptAdapterExecutionTests: XCTestCase {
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

    // MARK: - Remote execution slot

    func testSmokeTestAndCachedTransformAbandonAtMostOneExecutor() async throws {
        let server: StubServer = .init()
        server.install()
        let candidate: Data = .init(Self.busyLoop(milliseconds: 4_000).utf8)
        try AdapterRelease(version: "1.1.0", script: candidate).publish(to: server)
        let slow: AdapterGeneration = try generation(fakeScript(transform: "return '{}';", metadata: Self.busyLoop(milliseconds: 4_000)))

        for startsWithTransform in [true, false] {
            let sandbox: AdapterSandbox = .init()
            defer { sandbox.remove() }
            let store: ScriptAdapterStore = try sandbox.store()
            let engine: ScriptAdapterEngine = .init(store: store)
            _ = try await engine.currentGeneration()
            async let transformed: ScriptAdapterFault? = {
                try? await Task.sleep(nanoseconds: startsWithTransform ? 0 : 500_000_000)
                do {
                    _ = try await engine.transform(route: .records, rawData: Data("{}".utf8), generation: slow)
                    return nil
                } catch {
                    return error as? ScriptAdapterFault
                }
            }()
            async let refreshed: AdapterRefreshOutcome = {
                try? await Task.sleep(nanoseconds: startsWithTransform ? 500_000_000 : 0)
                return await store.refreshIfNeeded()
            }()
            let (fault, outcome) = await (transformed, refreshed)
            // 後から始めた方は、先の実行がタイムアウトした時点で、一度も実行されずに拒否される
            XCTAssertEqual(fault, startsWithTransform ? .executorTimeout : .generationUnavailable)
            XCTAssertEqual(outcome, .failed(startsWithTransform ? .generationUnavailable : .executorTimeout))
            XCTAssertEqual(sandbox.tracker.abandonedCount, 1)
            XCTAssertEqual(try sandbox.state().quarantinedSHAs, [startsWithTransform ? slow.sha256 : candidate.sha256HexString])
        }
    }

    func testRemoteSlotIsExclusiveAndSkipsCancelledWaiters() async throws {
        let tracker: AbandonedExecutorTracker = .init()
        let running: Locked<(current: Int, peak: Int)> = .init((0, 0))
        try await tracker.acquireRemoteSlot()
        let cancelled: Task<Void, any Error> = .init { try await tracker.acquireRemoteSlot() }
        try await Task.sleep(nanoseconds: 50_000_000)
        cancelled.cancel()
        let result: Result<Void, any Error> = await cancelled.result
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0 ..< 20 {
                group.addTask {
                    try await tracker.acquireRemoteSlot()
                    running.withValue { $0 = ($0.current + 1, max($0.peak, $0.current + 1)) }
                    await Task.yield()
                    running.withValue { $0.current -= 1 }
                    tracker.releaseRemoteSlot()
                }
            }
            tracker.releaseRemoteSlot()
            try await group.waitForAll()
        }
        XCTAssertEqual(running.withValue { $0.peak }, 1)

        XCTAssertTrue(tracker.recordAbandonment().isEmpty)
        do {
            try await tracker.acquireRemoteSlot()
            XCTFail("must throw")
        } catch {
            XCTAssertEqual(error as? ScriptAdapterFault, .generationUnavailable)
        }
    }

    func testGenerationQuarantinedWhileWaitingIsNotExecuted() async throws {
        let engine: ScriptAdapterEngine = try .init(store: sandbox.store(remoteUpdates: false))
        _ = try await engine.currentGeneration()
        let remote: AdapterGeneration = try generation(fakeScript(transform: "return '{}';"))
        try await sandbox.tracker.acquireRemoteSlot()
        let task: Task<Data, any Error> = .init {
            try await engine.transform(route: .records, rawData: Data("{}".utf8), generation: remote)
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        await engine.quarantine(remote)
        sandbox.tracker.releaseRemoteSlot()
        do {
            _ = try await task.value
            XCTFail("must throw")
        } catch {
            XCTAssertEqual(error as? ScriptAdapterFault, .generationUnavailable)
        }
    }
}

extension XCTestCase {
    static func busyLoop(milliseconds: Int) -> String {
        "var start = Date.now(); while (Date.now() - start < \(milliseconds)) {}"
    }

    func fakeScript(transform body: String, metadata: String = "") -> Data {
        Data("""
        globalThis.SplatNet3Adapter = Object.freeze({
          schemaVersion: 1,
          adapterVersion: '9.0.0',
          metadata: function () { \(metadata) return JSON.stringify({ queryHashes: {} }); },
          transform: function (route, json, budget) { \(body) }
        });
        """.utf8)
    }

    /// 署名の検証を通さずに、キャッシュされたリモート版として実行する
    func generation(_ script: Data) throws -> AdapterGeneration {
        let version: SemVer = try XCTUnwrap(SemVer("9.0.0"))
        return .init(source: .cached, version: version, sha256: script.sha256HexString, scriptData: script, queryHashes: [:])
    }
}
