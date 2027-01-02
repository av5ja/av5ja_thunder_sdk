//
//  Fixtures.swift
//  FireboltTests
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import CryptoKit
@testable import Firebolt
import Foundation
import Mudmouth
import XCTest

internal struct StoreError: Error {}

/// `@unchecked Sendable`: 値へのアクセスは全て`lock`で保護されている
internal final class Locked<Value>: @unchecked Sendable {
    private let lock: NSLock = .init()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withValue<T>(_ body: (inout Value) -> T) -> T {
        lock.withLock { body(&value) }
    }
}

internal final class MemoryStore: CredentialStore {
    private let state: Locked<(credential: UserInfo?, failure: (any Error)?)>

    var credential: UserInfo? {
        get { state.withValue { $0.credential } }
        set { state.withValue { $0.credential = newValue } }
    }

    var failure: (any Error)? {
        get { state.withValue { $0.failure } }
        set { state.withValue { $0.failure = newValue } }
    }

    init(_ credential: UserInfo?) {
        state = .init((credential, nil))
    }

    func load() throws -> UserInfo? {
        if let failure { throw failure }
        return credential
    }

    func save(_ credential: UserInfo) throws {
        if let failure { throw failure }
        self.credential = credential
    }

    func clear() throws {
        if let failure { throw failure }
        credential = nil
    }
}

// MARK: - Script adapter

/// パスごとに応答を返すサーバー。SplatNet3へのリクエストは`splatNet`に渡す
internal final class StubServer: Sendable {
    struct Reply {
        let status: Int
        let headers: [String: String]
        let data: Data
    }

    private let state: Locked<(replies: [String: Reply], requests: [URLRequest])> = .init(([:], []))

    var requests: [URLRequest] {
        state.withValue { $0.requests }
    }

    var paths: [String] {
        requests.compactMap { $0.url?.path }
    }

    func set(_ path: String, _ data: Data, status: Int = 200, headers: [String: String] = ["Content-Type": "application/json"]) {
        state.withValue { $0.replies[path] = .init(status: status, headers: headers, data: data) }
    }

    func reset() {
        state.withValue { $0 = ([:], []) }
    }

    func install(splatNet: StubURLProtocol.Handler? = nil) {
        StubURLProtocol.handler = { [state] request in
            let reply: Reply? = state.withValue { state in
                state.requests.append(request)
                return state.replies[request.url?.path ?? ""]
            }
            if request.isSplatNet3, let splatNet {
                return splatNet(request)
            }
            return .success((reply?.status ?? 404, reply?.data ?? Data()))
        }
        StubURLProtocol.headers = { [state] request in
            state.withValue { $0.replies[request.url?.path ?? ""]?.headers ?? [:] }
        }
    }
}

/// 署名して配信するスクリプト
internal struct AdapterRelease {
    var version: String
    var script: Data
    var scriptURL: String?
    var manifestVersion: Int = 1
    var schemaVersion: Int = 1
    var minSDKVersion: String = "1.0.0"
    var isSignatureTampered: Bool = false

    var scriptPath: String {
        "/v3/adapter/v1/\(version)/splatnet3-adapter.js"
    }

    /// 同梱のスクリプトのバージョンを差し替えて、`replacing`を順に適用する
    static func script(_ version: String, replacing: [(String, String)] = []) throws -> Data {
        var source: String = try XCTUnwrap(String(data: ScriptAdapterResources.bundled.script(), encoding: .utf8))
        let all: [(String, String)] = [("ADAPTER_VERSION = \"1.0.0\"", "ADAPTER_VERSION = \"\(version)\"")] + replacing
        for (target, replacement) in all {
            XCTAssertTrue(source.contains(target), target)
            source = source.replacingOccurrences(of: target, with: replacement)
        }
        return Data(source.utf8)
    }

    /// 入力に`TRIGGER_FAIL`が含まれる場合だけ失敗する。ゴールデンテストは通過する
    static func failingScript(_ version: String) throws -> Data {
        let entry = "function transform(route, rawJsonString, budgetMs) {"
        let guardClause = #"if (rawJsonString.includes("TRIGGER_FAIL")) { throw new Error("ADAPTER_ERR:INVALID_SCHEMA"); }"#
        return try script(version, replacing: [(entry, "\(entry)\n\(guardClause)")])
    }

    func manifest() throws -> ScriptAdapterManifest {
        let seed: [UInt8] = stride(from: 0, to: AdapterSandbox.seedHex.count, by: 2).compactMap { offset in
            UInt8(AdapterSandbox.seedHex.dropFirst(offset).prefix(2), radix: 16)
        }
        let key: Curve25519.Signing.PrivateKey = try .init(rawRepresentation: Data(seed))
        var signature: Data = try key.signature(for: unsignedManifest(signature: "").canonicalSigningPayload())
        if isSignatureTampered {
            signature[signature.startIndex] ^= 1
        }
        return unsignedManifest(signature: signature.base64EncodedString())
    }

    func publish(to server: StubServer) throws {
        try server.set(AdapterSandbox.manifestPath, JSONEncoder().encode(manifest()))
        server.set(scriptPath, script, headers: ["Content-Type": "text/javascript"])
    }

    private func unsignedManifest(signature: String) -> ScriptAdapterManifest {
        .init(
            manifestVersion: manifestVersion,
            keyId: "k1",
            publishedAt: "2027-01-02T00:00:00Z",
            schemaVersion: schemaVersion,
            version: version,
            minSDKVersion: minSDKVersion,
            scriptSHA256: script.sha256HexString,
            scriptSize: script.count,
            scriptURL: scriptURL ?? "https://api.splatnet3.com\(scriptPath)",
            signature: signature
        )
    }
}

/// 同梱のゴールデンデータから作るSplatNet3のレスポンス
internal enum GoldenPayload {
    static let templateSuffix: String = "20270102T030405_00000000-0000-4000-8000-000000000001"

    static func data(_ route: ScriptAdapterRoute) throws -> Data {
        try ScriptAdapterResources.bundled.golden(route)
    }

    /// `results`のゴールデンデータに含まれるリザルト詳細
    static func details() throws -> [[String: Any]] {
        let root: [String: Any] = try XCTUnwrap(JSONSerialization.jsonObject(with: data(.results)) as? [String: Any])
        let histories: [[String: Any]] = try XCTUnwrap(root["histories"] as? [[String: Any]])
        return try histories.flatMap { try XCTUnwrap($0["results"] as? [[String: Any]]) }
    }

    static func detailId(_ detail: [String: Any]) throws -> String {
        let data: [String: Any] = try XCTUnwrap(detail["data"] as? [String: Any])
        let body: [String: Any] = try XCTUnwrap(data["coopHistoryDetail"] as? [String: Any])
        return try XCTUnwrap(body["id"] as? String)
    }

    /// 1件目の詳細の時刻とUUIDを差し替える。プレイヤーIDに含まれる値も差し替える
    static func detail(playTime: Date, uuid: UUID) throws -> Data {
        let style: Date.ISO8601FormatStyle = .init(dateSeparator: .omitted, timeSeparator: .omitted, timeZone: .gmt)
        let time: String = playTime.formatted(style.year().month().day().time(includingFractionalSeconds: false))
        var root: [String: Any] = try XCTUnwrap(details().first)
        var data: [String: Any] = try XCTUnwrap(root["data"] as? [String: Any])
        var body: [String: Any] = try XCTUnwrap(data["coopHistoryDetail"] as? [String: Any])
        let suffix: String = "\(time)_\(uuid.uuidString.lowercased())"
        body["id"] = try retarget(body["id"], suffix: suffix)
        body["playedTime"] = playTime.formatted(.iso8601)
        body["myResult"] = try retargetMember(body["myResult"], suffix: suffix)
        body["memberResults"] = try XCTUnwrap(body["memberResults"] as? [Any]).map { try retargetMember($0, suffix: suffix) }
        data["coopHistoryDetail"] = body
        root["data"] = data
        return try JSONSerialization.data(withJSONObject: root)
    }

    private static func retargetMember(_ value: Any?, suffix: String) throws -> [String: Any] {
        var member: [String: Any] = try XCTUnwrap(value as? [String: Any])
        var player: [String: Any] = try XCTUnwrap(member["player"] as? [String: Any])
        player["id"] = try retarget(player["id"], suffix: suffix)
        member["player"] = player
        return member
    }

    private static func retarget(_ value: Any?, suffix: String) throws -> String {
        let encoded: String = try XCTUnwrap(value as? String)
        let decoded: String = try XCTUnwrap(Data(base64Encoded: encoded).flatMap { String(data: $0, encoding: .utf8) })
        return decoded.replacingOccurrences(of: templateSuffix, with: suffix).base64EncodedString
    }
}

/// 一時ディレクトリに保存し、`StubURLProtocol`以外には接続しないアダプターの実行環境
internal struct AdapterSandbox: Sendable {
    static let processRoot: URL = FileManager.default.temporaryDirectory.appendingPathComponent("FireboltTests-\(UUID().uuidString)", isDirectory: true)
    /// RFC 8032のテストベクター。秘密鍵が公開されているのでテスト専用
    static let seedHex: String = "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60"
    static let publicKeyBase64: String = "11qYAYKxCrfVS/7TyWQHOg7hcvPapiMlrwIaaPcHURo="
    static let manifestPath: String = "/v3/adapter/v1/manifest.json"
    static let manifestURLString: String = "https://api.splatnet3.com\(manifestPath)"

    private static let cleanup: Void = {
        atexit { try? FileManager.default.removeItem(at: AdapterSandbox.processRoot) }
    }()

    let root: URL
    let tracker: AbandonedExecutorTracker = .init()
    let clock: Locked<Date> = .init(Date(timeIntervalSince1970: 1_800_000_000))

    var cacheDirectory: URL {
        root.appendingPathComponent("ScriptAdapterCache", isDirectory: true)
    }

    var metadataDirectory: URL {
        root.appendingPathComponent("ScriptAdapterMeta", isDirectory: true)
    }

    var envelopeURL: URL {
        cacheDirectory.appendingPathComponent("active-envelope.json", isDirectory: false)
    }

    var markerURL: URL {
        metadataDirectory.appendingPathComponent("executing-sha.marker", isDirectory: false)
    }

    var stateStore: FileSecurityStateStore {
        .init(directory: metadataDirectory)
    }

    init() {
        _ = Self.cleanup
        root = Self.processRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    func configuration(
        remoteUpdates: Bool = true,
        stateStore: (any AdapterSecurityStateStore)? = nil
    ) throws -> ScriptAdapterStore.Configuration {
        let manifestURL: URL = try XCTUnwrap(URL(string: Self.manifestURLString))
        return makeConfiguration(manifestURL: manifestURL, remoteUpdates: remoteUpdates, stateStore: stateStore)
    }

    func store(remoteUpdates: Bool = true) throws -> ScriptAdapterStore {
        try .init(configuration: configuration(remoteUpdates: remoteUpdates))
    }

    /// リモート更新を行わない場合はマニフェストのURLを参照しないので、失敗しない
    func engine(remoteUpdates: Bool) -> ScriptAdapterEngine {
        let manifestURL: URL = .init(fileURLWithPath: "/")
        let url: URL = remoteUpdates ? URL(string: Self.manifestURLString) ?? manifestURL : manifestURL
        return .init(store: .init(configuration: makeConfiguration(manifestURL: url, remoteUpdates: remoteUpdates)))
    }

    func state() throws -> AdapterSecurityState {
        try XCTUnwrap(stateStore.load())
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeConfiguration(
        manifestURL: URL,
        remoteUpdates: Bool,
        stateStore: (any AdapterSecurityStateStore)? = nil
    ) -> ScriptAdapterStore.Configuration {
        var configuration: ScriptAdapterStore.Configuration = .init(cacheDirectory: cacheDirectory, stateStore: stateStore ?? self.stateStore)
        let session: URLSessionConfiguration = .ephemeral
        session.protocolClasses = [StubURLProtocol.self]
        configuration.fetcher = .init(configuration: session)
        configuration.pinnedKeys = [.init(id: "k1", rawPublicKeyBase64: Self.publicKeyBase64)]
        configuration.manifestURL = { manifestURL }
        configuration.remoteUpdatesEnabled = remoteUpdates
        configuration.tracker = tracker
        configuration.now = { [clock] in clock.withValue { $0 } }
        return configuration
    }
}

extension XCTestCase {
    static func token(sub: Int = 1, expiresIn: TimeInterval = 3_600) throws -> String {
        let now: Int = .init(Date().timeIntervalSince1970)
        let header = #"{"alg":"RS256"}"#
        let payload = """
        {"aud":"???~~~","sub":\(sub),"exp":\(now + Int(expiresIn)),"iat":\(now),"typ":"id_token","links":{"networkServiceAccount":{"id":"nsa-id"}}}
        """
        return [header.base64EncodedString, payload.base64EncodedString, "signature"].joined(separator: ".")
    }

    static func credential(_ bulletToken: String) throws -> UserInfo {
        try .init(bulletToken: bulletToken, gameWebToken: token(), version: "1.0.0", userAgent: "ua")
    }

    /// `expiresIn`は外から指定できないので、エンコード結果を書き換えて期限切れにする
    static func expired(_ credential: UserInfo) throws -> UserInfo {
        var object: [String: Any] = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(credential)) as? [String: Any])
        object["bulletToken"] = ["token": credential.bulletToken.token, "expiresIn": 0] as [String: Any]
        return try JSONDecoder().decode(UserInfo.self, from: JSONSerialization.data(withJSONObject: object))
    }

    static func schedule(id: String) -> CoopScheduleQuery.Schedule {
        .init(
            id: id,
            startTime: nil,
            endTime: nil,
            mode: .REGULAR,
            rule: .REGULAR,
            stageId: .init(rawValue: 1),
            bossId: nil,
            weaponList: [],
            rareWeapons: []
        )
    }

    /// 省略した場合は、一時ディレクトリを利用してリモート更新を行わないエンジンを注入する
    static func firebolt(store: any CredentialStore, adapterEngine: ScriptAdapterEngine? = nil) -> Firebolt {
        let configuration: URLSessionConfiguration = .ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let engine: ScriptAdapterEngine = adapterEngine ?? AdapterSandbox().engine(remoteUpdates: false)
        return .init(configuration: configuration, store: store, adapterEngine: engine)
    }

    static func firebolt() throws -> Firebolt {
        try firebolt(store: MemoryStore(credential("token")))
    }

    func assertFetch(status: Int, _ verify: @escaping (any Error) -> Void) async throws {
        StubURLProtocol.handler = { _ in .success((status, Data("{}".utf8))) }
        try await assertFetchFails(verify)
    }

    func assertFetchFails(store: (any CredentialStore)? = nil, _ verify: @escaping (any Error) -> Void) async throws {
        let firebolt: Firebolt = try store.map { Self.firebolt(store: $0) } ?? Self.firebolt()
        do {
            _ = try await firebolt.fetch(CoopHistoryQuery())
            XCTFail("must throw")
        } catch {
            verify(error)
        }
    }
}

extension URLRequest {
    /// Persisted Queryのハッシュ
    var queryHash: String? {
        let extensions = graphQLBody["extensions"] as? [String: Any]
        return (extensions?["persistedQuery"] as? [String: Any])?["sha256Hash"] as? String
    }

    var detailId: String? {
        (graphQLBody["variables"] as? [String: Any])?["coopHistoryDetailId"] as? String
    }

    private var graphQLBody: [String: Any] {
        (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any] ?? [:]
    }
}
