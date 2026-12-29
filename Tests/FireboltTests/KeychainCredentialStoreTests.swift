//
//  KeychainCredentialStoreTests.swift
//  FireboltTests
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

@testable import Firebolt
import Foundation
import Mudmouth
import QuantumLeapKeychain
import Security
import XCTest

internal final class KeychainCredentialStoreTests: XCTestCase {
    override func setUp() {
        super.setUp()
        StubURLProtocol.handler = nil
    }

    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    func testSaveLoadAndClearRoundTripPreservesKeyAndJSONFormat() throws {
        let keychain: InMemoryKeychainStore = .init()
        let store: KeychainCredentialStore = .init(keychain: keychain, usesSimulatorSecrets: false)

        XCTAssertNil(try store.load())

        let expected: UserInfo = try Self.credential("bullet-token")
        try store.save(expected)

        XCTAssertEqual(KeychainCredentialStore.credentialKey, "8cfd2cfbf64614c7e9f87286f076fb45a5a36605627e38a633962d524c4abefb")
        XCTAssertEqual(keychain.storedKeys, [KeychainCredentialStore.credentialKey])

        let rawData: Data = try XCTUnwrap(try keychain.data(forKey: KeychainCredentialStore.credentialKey))
        let json: [String: Any] = try XCTUnwrap(JSONSerialization.jsonObject(with: rawData) as? [String: Any])
        XCTAssertNotNil(json["bullet_token"])
        XCTAssertNotNil(json["game_web_token"])
        XCTAssertEqual(json["user_agent"] as? String, expected.userAgent)

        let loaded: UserInfo = try XCTUnwrap(try store.load())
        XCTAssertEqual(loaded.bulletToken.token, expected.bulletToken.token)
        XCTAssertEqual(loaded.gameWebToken.rawValue, expected.gameWebToken.rawValue)
        XCTAssertEqual(loaded.version, expected.version)
        XCTAssertEqual(loaded.userAgent, expected.userAgent)

        try store.clear()
        XCTAssertTrue(keychain.storedKeys.isEmpty)
        XCTAssertNil(try store.load())

        try store.clear()
    }

    func testNotFoundAndCorruptedDataMapToNil() throws {
        let keychain: InMemoryKeychainStore = .init()
        let store: KeychainCredentialStore = .init(keychain: keychain, usesSimulatorSecrets: false)

        keychain.forcedError = .notFound
        XCTAssertNil(try store.load())
        try store.clear()

        keychain.forcedError = nil
        try keychain.set(Data("not-json".utf8), forKey: KeychainCredentialStore.credentialKey)
        XCTAssertNil(try store.load())

        let brokenJWTJSON: String = """
        {"bullet_token":{"token":"t","expires_in":"2099-01-01T00:00:00Z"},"game_web_token":"broken","version":"1","user_agent":"ua"}
        """
        try keychain.set(Data(brokenJWTJSON.utf8), forKey: KeychainCredentialStore.credentialKey)
        XCTAssertNil(try store.load())
    }

    func testKeychainErrorsPropagateAndAreNotConflatedWithUnauthorized() async throws {
        let keychain: InMemoryKeychainStore = .init()
        let store: KeychainCredentialStore = .init(keychain: keychain, usesSimulatorSecrets: false)
        let credential: UserInfo = try Self.credential("bullet-token")

        keychain.isLocked = true
        XCTAssertThrowsError(try store.load()) { error in
            XCTAssertEqual(error as? KeychainError, .locked)
        }
        XCTAssertThrowsError(try store.save(credential)) { error in
            XCTAssertEqual(error as? KeychainError, .locked)
        }
        XCTAssertThrowsError(try store.clear()) { error in
            XCTAssertEqual(error as? KeychainError, .locked)
        }

        StubURLProtocol.handler = { _ in
            XCTFail("must not send a request when Keychain is locked")
            return .failure(URLError(.badURL))
        }
        try await assertFetchFails(store: store) { error in
            XCTAssertEqual(error as? KeychainError, .locked)
        }

        keychain.forcedError = .osStatus(errSecAuthFailed)
        try await assertFetchFails(store: store) { error in
            XCTAssertEqual(error as? KeychainError, .osStatus(errSecAuthFailed))
        }

        keychain.forcedError = nil
        keychain.isLocked = false
        try await assertFetchFails(store: store) { error in
            XCTAssertEqual(error as? SPError, .Unauthorized)
        }
    }
}
