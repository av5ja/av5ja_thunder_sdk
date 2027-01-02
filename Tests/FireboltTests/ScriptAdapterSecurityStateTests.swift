//
//  ScriptAdapterSecurityStateTests.swift
//  FireboltTests
//
//  Created by tkgstrator on 2027/01/02.
//  Copyright © 2027 Magi, Corporation. All rights reserved.
//

@testable import Firebolt
import Foundation
import Mudmouth
import XCTest

/// 読み込みや保存を失敗させられる`FileSecurityStateStore`
private final class FaultyStateStore: AdapterSecurityStateStore {
    let base: FileSecurityStateStore
    let canLoad: Locked<Bool> = .init(true)
    let canSave: Locked<Bool> = .init(true)

    init(_ base: FileSecurityStateStore) {
        self.base = base
    }

    func load() throws -> AdapterSecurityState? {
        guard canLoad.withValue({ $0 }) else { throw StoreError() }
        return try base.load()
    }

    func save(_ state: AdapterSecurityState) throws {
        guard canSave.withValue({ $0 }) else { throw StoreError() }
        try base.save(state)
    }
}

internal final class ScriptAdapterSecurityStateTests: XCTestCase {
    private var sandbox: AdapterSandbox = .init()
    private var server: StubServer = .init()

    override func setUp() {
        super.setUp()
        sandbox = .init()
        server = .init()
        server.install()
    }

    override func tearDown() {
        StubURLProtocol.handler = nil
        sandbox.remove()
        super.tearDown()
    }

    func testCorruptSecurityStateFailsClosed() async throws {
        try publish("1.2.0")
        let installed: AdapterRefreshOutcome = try await sandbox.store().refreshIfNeeded()
        XCTAssertEqual(installed, .updated)
        let corrupt: Data = .init("{broken".utf8)
        try corrupt.write(to: sandbox.stateStore.url)
        let marker: Data = .init(String(repeating: "a", count: 64).utf8)
        try marker.write(to: sandbox.markerURL)
        let requestCount: Int = server.requests.count

        try publish("1.3.0")
        sandbox.clock.withValue { $0 += 90_000 }
        let store: ScriptAdapterStore = try sandbox.store()
        try await assertBundledOnly(store)
        await store.quarantine(.init(repeating: "b", count: 64))
        XCTAssertEqual(server.requests.count, requestCount)
        // 壊れた状態を空の状態で上書きせず、強制終了の記録も残す
        XCTAssertEqual(try Data(contentsOf: sandbox.stateStore.url), corrupt)
        XCTAssertEqual(try Data(contentsOf: sandbox.markerURL), marker)
    }

    func testSecurityStateFailureKeepsCrashMarkerUntilSaved() async throws {
        let script: Data = try publish("1.1.0")
        let installed: AdapterRefreshOutcome = try await sandbox.store().refreshIfNeeded()
        XCTAssertEqual(installed, .updated)
        let marker: Data = .init(script.sha256HexString.utf8)
        try marker.write(to: sandbox.markerURL)

        let stateStore: FaultyStateStore = .init(sandbox.stateStore)
        let store: ScriptAdapterStore = try self.store(stateStore)
        for failing in [stateStore.canLoad, stateStore.canSave] {
            failing.withValue { $0 = false }
            try await assertBundledOnly(store)
            XCTAssertEqual(try Data(contentsOf: sandbox.markerURL), marker)
            XCTAssertEqual(try sandbox.state().crashStrikes, [:])
            failing.withValue { $0 = true }
        }

        // 復旧すると、失敗した回数に関係なく1回だけ記録する
        let current: AdapterGeneration = try await store.currentGeneration()
        XCTAssertEqual(current.source, .cached)
        XCTAssertEqual(try sandbox.state().crashStrikes, [script.sha256HexString: 1])
        XCTAssertFalse(FileManager.default.fileExists(atPath: sandbox.markerURL.path))
    }

    func testUpdateIsNotPromotedUnlessSecurityStateIsSaved() async throws {
        let stateStore: FaultyStateStore = .init(sandbox.stateStore)
        let store: ScriptAdapterStore = try self.store(stateStore)
        _ = try await store.currentGeneration()
        try publish("1.1.0")
        stateStore.canSave.withValue { $0 = false }
        var outcome: AdapterRefreshOutcome = await store.refreshIfNeeded()
        XCTAssertEqual(outcome, .failed(.storageUnavailable))
        XCTAssertTrue(server.paths.contains { $0.hasSuffix(".js") })
        outcome = await store.forceRefreshIfAllowed()
        XCTAssertEqual(outcome, .failed(.storageUnavailable))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sandbox.envelopeURL.path))
        XCTAssertNil(try sandbox.state().highestAcceptedVersion)
        var current: AdapterGeneration = try await store.currentGeneration()
        XCTAssertEqual(current.source, .bundled)

        stateStore.canSave.withValue { $0 = true }
        outcome = await store.forceRefreshIfAllowed()
        XCTAssertEqual(outcome, .updated)
        current = try await store.currentGeneration()
        XCTAssertEqual(current.source, .cached)
        XCTAssertEqual(try sandbox.state().highestAcceptedVersion, "1.1.0")
    }

    func testFailedEnvelopeWriteRestoresVersionFloor() async throws {
        let store: ScriptAdapterStore = try sandbox.store()
        _ = try await store.currentGeneration()
        try publish("1.1.0")
        // ディレクトリの代わりにファイルを置いて、書き込みを失敗させる
        try Data().write(to: sandbox.cacheDirectory)
        var outcome: AdapterRefreshOutcome = await store.refreshIfNeeded()
        XCTAssertEqual(outcome, .failed(.storageUnavailable))
        XCTAssertNil(try sandbox.state().highestAcceptedVersion)
        try FileManager.default.removeItem(at: sandbox.cacheDirectory)
        outcome = await store.forceRefreshIfAllowed()
        XCTAssertEqual(outcome, .updated)
    }

    func testUnsavedQuarantineIsWrittenByNextSave() async throws {
        let script: Data = try publish("1.1.0")
        let stateStore: FaultyStateStore = .init(sandbox.stateStore)
        let store: ScriptAdapterStore = try self.store(stateStore)
        let installed: AdapterRefreshOutcome = await store.refreshIfNeeded()
        XCTAssertEqual(installed, .updated)
        stateStore.canSave.withValue { $0 = false }
        await store.quarantine(script.sha256HexString)
        let current: AdapterGeneration = try await store.currentGeneration()
        XCTAssertEqual(current.source, .bundled)
        XCTAssertEqual(try sandbox.state().quarantinedSHAs, [])
        stateStore.canSave.withValue { $0 = true }
        let outcome: AdapterRefreshOutcome = await store.forceRefreshIfAllowed()
        XCTAssertEqual(outcome, .failed(.quarantined))
        XCTAssertEqual(try sandbox.state().quarantinedSHAs, [script.sha256HexString])
    }

    // MARK: - Helpers

    @discardableResult
    private func publish(_ version: String, script: Data? = nil) throws -> Data {
        let script: Data = try script ?? AdapterRelease.script(version)
        try AdapterRelease(version: version, script: script).publish(to: server)
        return script
    }

    private func store(_ stateStore: FaultyStateStore) throws -> ScriptAdapterStore {
        try .init(configuration: sandbox.configuration(stateStore: stateStore))
    }

    /// セキュリティ状態を利用できない間は、キャッシュの読み込みも更新も行わない
    private func assertBundledOnly(_ store: ScriptAdapterStore, line: UInt = #line) async throws {
        let current: AdapterGeneration = try await store.currentGeneration()
        XCTAssertEqual(current.source, .bundled, line: line)
        let isCompromised: Bool = await store.isSecurityStateCompromised
        XCTAssertTrue(isCompromised, line: line)
        var outcomes: [AdapterRefreshOutcome] = []
        await outcomes.append(store.refreshIfNeeded())
        await outcomes.append(store.forceRefreshIfAllowed())
        XCTAssertEqual(outcomes, [.disabled, .disabled], line: line)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sandbox.envelopeURL.path), line: line)
    }
}
