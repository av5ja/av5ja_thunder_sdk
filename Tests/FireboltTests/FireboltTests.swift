//
//  FireboltTests.swift
//  FireboltTests
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import Alamofire
@testable import Firebolt
import Foundation
import Mudmouth
import XCTest

/// `RealmManager`と同じように、指定イニシャライザを追加せずに継承する
private final class Subclass: Firebolt, @unchecked Sendable {}

private struct FailingInstall {
    let sandbox: AdapterSandbox
    let server: StubServer
    let store: ScriptAdapterStore
}

internal final class FireboltTests: XCTestCase {
    override func setUp() {
        super.setUp()
        StubURLProtocol.handler = nil
    }

    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    // MARK: - Error classification

    func testUnauthorizedStatus() async throws {
        // SplatNet3の403も再ログインが必要なエラーとして扱う
        for status in [401, 403] {
            try await assertFetch(status: status) { error in
                guard case .Unauthorized? = error as? SPError else {
                    return XCTFail("\(status): \(error)")
                }
            }
        }
    }

    func testOtherStatusesAreNotUnauthorized() async throws {
        for status in [400, 404, 429, 500, 503] {
            try await assertFetch(status: status) { error in
                guard case .StatusCode(_, status)? = error as? SPError else {
                    return XCTFail("\(status): \(error)")
                }
            }
        }
    }

    func testTransportErrors() async throws {
        StubURLProtocol.handler = { _ in .failure(URLError(.timedOut)) }
        try await assertFetchFails { XCTAssertEqual($0 as? SPError, .RequestTimeout) }
        StubURLProtocol.handler = { _ in .failure(URLError(.notConnectedToInternet)) }
        try await assertFetchFails { XCTAssertEqual($0 as? SPError, .SessionTaskFailed) }
    }

    func testDispatchClassifiesServerErrorAndDecodingFailure() async throws {
        let firebolt: Firebolt = try Self.firebolt()
        let server: StubServer = .init()
        server.install(splatNet: { _ in .success((503, Data("{}".utf8))) })
        do {
            _ = try await firebolt.getCoopHistory()
            XCTFail("must throw")
        } catch let SPError.StatusCode(_, status) {
            XCTAssertEqual(status, 503)
        }

        server.install(splatNet: { _ in .success((200, Data(#"{"name":"secret-player-name"}"#.utf8))) })
        do {
            _ = try await firebolt.getCoopHistory()
            XCTFail("must throw")
        } catch let error as SPError {
            guard case .DecodingFailed = error else {
                return XCTFail("\(error)")
            }
            XCTAssertFalse("\(error) \(error.localizedDescription)".contains("secret"))
        }
        // 変換は端末上で行うので、SplatNet3以外には送信しない
        XCTAssertEqual(server.requests.count, 2)
        XCTAssertTrue(server.requests.allSatisfy(\.isSplatNet3))
    }

    func testCancellationIsPreserved() async throws {
        let started: XCTestExpectation = expectation(description: "request started")
        StubURLProtocol.handler = { _ in
            started.fulfill()
            return nil
        }
        let firebolt: Firebolt = try Self.firebolt()
        let task: Task<Data, any Error> = Task {
            try await firebolt.fetch(CoopHistoryQuery())
        }
        await fulfillment(of: [started], timeout: 5)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("must throw")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
    }

    func testErrorMappingPreservesCancellation() {
        let errors: [any Error] = [
            CancellationError(),
            URLError(.cancelled),
            AFError.explicitlyCancelled,
            AFError.sessionTaskFailed(error: URLError(.cancelled)),
            AFError.createURLRequestFailed(error: CancellationError()),
        ]
        for error in errors {
            XCTAssertTrue(SPError.map(error, response: nil) is CancellationError, "\(error)")
        }
    }

    // MARK: - Authentication

    func testMissingOrExpiredCredentialIsUnauthorizedWithoutHittingNetwork() async throws {
        StubURLProtocol.handler = { _ in
            XCTFail("must not send a request")
            return .failure(URLError(.badURL))
        }
        try await assertFetchFails(store: MemoryStore(nil)) { XCTAssertEqual($0 as? SPError, .Unauthorized) }
        let expired: UserInfo = try Self.expired(Self.credential("expired"))
        XCTAssertTrue(expired.requiresRefresh)
        try await assertFetchFails(store: MemoryStore(expired)) { XCTAssertEqual($0 as? SPError, .Unauthorized) }
    }

    func testCredentialLoadFailureIsNotUnauthorized() async throws {
        let store: MemoryStore = .init(nil)
        store.failure = StoreError()
        try await assertFetchFails(store: store) { XCTAssertTrue($0 is StoreError, "\($0)") }
    }

    func testInterceptorIsSharedAndTracksStoredCredential() throws {
        let store: MemoryStore = try .init(Self.credential("old"))
        let firebolt: Firebolt = Self.firebolt(store: store)
        let interceptor = try firebolt.authenticationInterceptor()
        XCTAssertTrue(try firebolt.authenticationInterceptor() === interceptor)
        XCTAssertEqual(interceptor.credential?.bulletToken.token, "old")

        store.credential = try Self.credential("new")
        XCTAssertTrue(try firebolt.authenticationInterceptor() === interceptor)
        XCTAssertEqual(interceptor.credential?.bulletToken.token, "new")
    }

    func testRetriesWithNewerStoredCredential() async throws {
        let renewed: UserInfo = try Self.credential("new")
        for status in [401, 403] {
            let store: MemoryStore = try .init(Self.credential("old"))
            StubURLProtocol.handler = { request in
                guard request.value(forHTTPHeaderField: "Authorization") == "Bearer new" else {
                    store.credential = renewed
                    return .success((status, Data("{}".utf8)))
                }
                return .success((200, Data("ok".utf8)))
            }
            let data: Data = try await Self.firebolt(store: store).fetch(CoopHistoryQuery())
            XCTAssertEqual(data, Data("ok".utf8), "\(status)")
        }
    }

    func testRefreshAlwaysCompletesExactlyOnce() throws {
        let current: UserInfo = try Self.credential("current")
        let failing: MemoryStore = .init(nil)
        failing.failure = StoreError()
        let cases: [(store: MemoryStore, succeeds: Bool)] = try [
            (MemoryStore(nil), false),
            (MemoryStore(current), false),
            (failing, false),
            (MemoryStore(Self.credential("renewed")), true),
        ]
        for (store, succeeds) in cases {
            let results: Locked<[Bool]> = .init([])
            CredentialAuthenticator(store: store).refresh(current, for: .default, completion: { result in
                results.withValue { $0.append((try? result.get()) != nil) }
            })
            XCTAssertEqual(results.withValue { $0 }, [succeeds])
        }
    }

    // MARK: - configure

    func testConfigureSavesCredentialAndPropagatesFailures() throws {
        let store: MemoryStore = .init(nil)
        let gameWebToken: String = try Self.token()
        XCTAssertFalse(try Firebolt.configure(bulletToken: nil, gameWebToken: gameWebToken, version: "1", userAgent: "ua", store: store))
        XCTAssertNil(store.credential)
        XCTAssertTrue(try Firebolt.configure(bulletToken: "b", gameWebToken: gameWebToken, version: "1", userAgent: "ua", store: store))
        XCTAssertEqual(store.credential?.bulletToken.token, "b")
        XCTAssertThrowsError(try Firebolt.configure(bulletToken: "b", gameWebToken: "broken", version: "1", userAgent: "ua", store: store))

        store.failure = StoreError()
        XCTAssertThrowsError(try Firebolt.configure(bulletToken: "b", gameWebToken: gameWebToken, version: "1", userAgent: "ua", store: store)) { error in
            XCTAssertTrue(error is StoreError)
        }
    }

    // MARK: - Compatibility

    func testSubclassKeepsSessionInitializers() {
        XCTAssertTrue(type(of: Subclass() as Firebolt) == Subclass.self)
    }

    func testSDKVersionMatchesVersionFile() throws {
        let root: URL = .init(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let version: String = try .init(contentsOf: root.appendingPathComponent("VERSION"), encoding: .utf8)
        XCTAssertEqual(Firebolt.sdkVersion, version.trimmingCharacters(in: .whitespacesAndNewlines))
        XCTAssertEqual(Firebolt.sdkVersion, "1.0.0")
    }

    func testCoopSchedulesRejectsRedirectAndHTML() async throws {
        let server: StubServer = .init()
        server.install()
        server.set("/v3/schedules", Data(), status: 302, headers: ["Location": "/docs"])
        server.set("/docs", Data(#"{"schedules":[]}"#.utf8))
        do {
            _ = try await Self.firebolt().getCoopSchedules()
            XCTFail("must throw")
        } catch let SPError.StatusCode(_, status) {
            XCTAssertEqual(status, 302)
        }
        XCTAssertEqual(server.paths, ["/v3/schedules"])

        server.set("/v3/schedules", Data("<html></html>".utf8), headers: ["Content-Type": "text/html"])
        do {
            _ = try await Self.firebolt().getCoopSchedules()
            XCTFail("must throw")
        } catch {
            XCTAssertEqual(error as? SPError, .ResponseValidationFailed)
        }
    }

    // MARK: - Local transformation and auto-heal

    func testDispatchTransformsLocallyWithoutAPIRequests() async throws {
        let server: StubServer = .init()
        try server.install(splatNet: Self.goldenSplatNet())
        let firebolt: Firebolt = try Self.firebolt()
        let records = try await firebolt.getCoopRecord()
        XCTAssertFalse(records.stageRecords.isEmpty)
        let histories = try await firebolt.getCoopHistory()
        XCTAssertEqual(histories.histories.map(\.results.count), [2, 1])
        _ = try await firebolt.getWeaponRecord()
        let results = try await firebolt.getCoopResults()
        XCTAssertEqual(results.histories.map(\.results.count), [2, 1])
        XCTAssertEqual(server.requests.count, 7)
        XCTAssertTrue(server.requests.allSatisfy(\.isSplatNet3), "\(server.paths)")
    }

    func testFailingCachedScriptIsReplacedByNewerRelease() async throws {
        let install: FailingInstall = try await installFailingScript()
        let (sandbox, server, store) = (install.sandbox, install.server, install.store)
        try AdapterRelease(version: "1.2.0", script: AdapterRelease.script("1.2.0")).publish(to: server)
        let firebolt: Firebolt = try Self.firebolt(store: MemoryStore(Self.credential("token")), adapterEngine: .init(store: store))
        let records = try await firebolt.getCoopRecord()
        XCTAssertFalse(records.stageRecords.isEmpty)
        let current: AdapterGeneration = try await store.currentGeneration()
        XCTAssertEqual(current.version, SemVer("1.2.0"))
        XCTAssertTrue(try sandbox.state().quarantinedSHAs.isEmpty)
        // 取得済みのレスポンスを再利用する
        XCTAssertEqual(server.requests.filter(\.isSplatNet3).count, 1)
    }

    func testFailingCachedScriptFallsBackToBundledAndIsQuarantined() async throws {
        let install: FailingInstall = try await installFailingScript()
        let (sandbox, server, store) = (install.sandbox, install.server, install.store)
        let failing: AdapterGeneration = try await store.currentGeneration()
        let firebolt: Firebolt = try Self.firebolt(store: MemoryStore(Self.credential("token")), adapterEngine: .init(store: store))
        let records = try await firebolt.getCoopRecord()
        XCTAssertFalse(records.stageRecords.isEmpty)
        XCTAssertEqual(try sandbox.state().quarantinedSHAs, [failing.sha256])
        XCTAssertFalse(FileManager.default.fileExists(atPath: sandbox.envelopeURL.path))
        let current: AdapterGeneration = try await store.currentGeneration()
        XCTAssertEqual(current.source, .bundled)
        XCTAssertEqual(server.requests.filter(\.isSplatNet3).count, 1)
    }

    func testUnknownWeaponTriggersRefreshBeforeFailing() async throws {
        let sandbox: AdapterSandbox = .init()
        addTeardownBlock { sandbox.remove() }
        let hash: String = .init(repeating: "f", count: 64)
        let known = "6e58a0747ab899badcb6f351512c6034e0a49bd6453281f32c7f550a2132fd65"
        let original: String = try XCTUnwrap(String(data: GoldenPayload.data(.histories), encoding: .utf8))
        let payload: Data = .init(original.replacingOccurrences(of: known, with: hash).utf8)
        let server: StubServer = .init()
        server.install(splatNet: { _ in .success((200, payload)) })
        let engine: ScriptAdapterEngine = try .init(store: sandbox.store())
        let firebolt: Firebolt = try Self.firebolt(store: MemoryStore(Self.credential("token")), adapterEngine: engine)
        do {
            _ = try await firebolt.getCoopHistory()
            XCTFail("must throw")
        } catch let SPError.UnsupportedHash(value) {
            XCTAssertEqual(value, hash)
        }
        XCTAssertEqual(server.paths.filter { $0 == AdapterSandbox.manifestPath }.count, 1)

        // ハッシュに対応した版が配信されると成功する
        let table = "var WEAPON_HASH_TO_ID = Object.freeze({"
        let script: Data = try AdapterRelease.script("1.1.0", replacing: [(table, "\(table)\n\"\(hash)\": 0,")])
        try AdapterRelease(version: "1.1.0", script: script).publish(to: server)
        sandbox.clock.withValue { $0 += 301 }
        let histories = try await firebolt.getCoopHistory()
        XCTAssertEqual(histories.histories.count, 2)
    }
}

// MARK: - Standalone requests

extension FireboltTests {
    func testStandaloneHistoryDetailUsesHashOfActiveGeneration() async throws {
        let sandbox: AdapterSandbox = .init()
        addTeardownBlock { sandbox.remove() }
        let bundledHash: String = SHA256Hash.CoopHistoryDetailQuery.rawValue
        let updatedHash: String = .init(repeating: "a", count: 64)
        let server: StubServer = .init()
        server.install(splatNet: { _ in .success((200, Data("{}".utf8))) })
        let store: ScriptAdapterStore = try sandbox.store()
        let firebolt: Firebolt = try Self.firebolt(store: MemoryStore(Self.credential("token")), adapterEngine: .init(store: store))
        let resultId: CoopHistoryDetail.Id = .init(nplnUserId: "goldenuser0000000001", playTime: .init(timeIntervalSince1970: 0), uuid: UUID())

        _ = try await firebolt.getCoopHistoryDetail(resultId: resultId)
        let script: Data = try AdapterRelease.script("1.1.0", replacing: [(bundledHash, updatedHash)])
        try AdapterRelease(version: "1.1.0", script: script).publish(to: server)
        let outcome: AdapterRefreshOutcome = await store.refreshIfNeeded()
        XCTAssertEqual(outcome, .updated)
        _ = try await firebolt.getCoopHistoryDetail(resultId: resultId)
        let requests: [URLRequest] = server.requests.filter(\.isSplatNet3)
        XCTAssertEqual(requests.map(\.queryHash), [bundledHash, updatedHash])
        XCTAssertEqual(requests.map(\.detailId), [resultId.id, resultId.id])
    }
}

private extension FireboltTests {
    /// `records`の変換に失敗するリモート版をインストールする
    func installFailingScript() async throws -> FailingInstall {
        let sandbox: AdapterSandbox = .init()
        addTeardownBlock { sandbox.remove() }
        var root: [String: Any] = try XCTUnwrap(JSONSerialization.jsonObject(with: GoldenPayload.data(.records)) as? [String: Any])
        root["marker"] = "TRIGGER_FAIL"
        let payload: Data = try JSONSerialization.data(withJSONObject: root)
        let server: StubServer = .init()
        server.install(splatNet: { _ in .success((200, payload)) })
        try AdapterRelease(version: "1.1.0", script: AdapterRelease.failingScript("1.1.0")).publish(to: server)
        let store: ScriptAdapterStore = try sandbox.store()
        let outcome: AdapterRefreshOutcome = await store.refreshIfNeeded()
        XCTAssertEqual(outcome, .updated)
        return .init(sandbox: sandbox, server: server, store: store)
    }
}

extension XCTestCase {
    /// SplatNet3の代わりにゴールデンデータを返す
    static func goldenSplatNet() throws -> StubURLProtocol.Handler {
        let responses: [String: Data] = try [
            SHA256Hash.CoopRecordQuery.rawValue: GoldenPayload.data(.records),
            SHA256Hash.CoopHistoryQuery.rawValue: GoldenPayload.data(.histories),
            SHA256Hash.WeaponRecordQuery.rawValue: GoldenPayload.data(.weaponRecords),
        ]
        let details: [String: Data] = try .init(uniqueKeysWithValues: GoldenPayload.details().map { detail in
            try (GoldenPayload.detailId(detail), JSONSerialization.data(withJSONObject: detail))
        })
        return { request in
            let data: Data? = request.detailId.map { details[$0] } ?? responses[request.queryHash ?? ""]
            return .success((data == nil ? 404 : 200, data ?? Data()))
        }
    }
}
