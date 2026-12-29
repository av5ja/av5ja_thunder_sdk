//
//  Fixtures.swift
//  FireboltTests
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

@testable import Firebolt
import Foundation
import Mudmouth
import XCTest

internal struct ResultBody: Decodable {
    struct History: Decodable {
        let schedule: Schedule
        let results: [Result]
    }

    struct Schedule: Decodable {
        let id: String
    }

    struct Result: Decodable {
        let index: Int
    }

    let histories: [History]
}

internal struct StoreError: Error {}

/// `@unchecked Sendable`: 値へのアクセスは全て`lock`で保護されている
internal final class Locked<Value>: @unchecked Sendable {
    private let lock: NSLock = .init()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withValue<T>(_ body: (inout Value) -> T) -> T {
        lock.withLock({ body(&value) })
    }
}

internal final class MemoryStore: CredentialStore {
    private let state: Locked<(credential: UserInfo?, failure: (any Error)?)>

    var credential: UserInfo? {
        get { state.withValue({ $0.credential }) }
        set { state.withValue({ $0.credential = newValue }) }
    }

    var failure: (any Error)? {
        get { state.withValue({ $0.failure }) }
        set { state.withValue({ $0.failure = newValue }) }
    }

    init(_ credential: UserInfo?) {
        self.state = .init((credential, nil))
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

extension XCTestCase {
    static func token(sub: Int = 1, expiresIn: TimeInterval = 3_600) throws -> String {
        let now: Int = .init(Date().timeIntervalSince1970)
        let header: String = #"{"alg":"RS256"}"#
        let payload: String = """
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

    static func firebolt(store: any CredentialStore) -> Firebolt {
        let configuration: URLSessionConfiguration = .ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return .init(configuration: configuration, store: store)
    }

    static func firebolt() throws -> Firebolt {
        firebolt(store: MemoryStore(try credential("token")))
    }

    func assertFetch(status: Int, _ verify: @escaping (any Error) -> Void) async throws {
        StubURLProtocol.handler = { _ in .success((status, Data("{}".utf8))) }
        try await assertFetchFails(verify)
    }

    func assertFetchFails(store: (any CredentialStore)? = nil, _ verify: @escaping (any Error) -> Void) async throws {
        let firebolt: Firebolt = try store.map({ Self.firebolt(store: $0) }) ?? Self.firebolt()
        do {
            _ = try await firebolt.fetch(CoopHistoryQuery())
            XCTFail("must throw")
        } catch {
            verify(error)
        }
    }
}
