import Foundation
import NIO
import NIOHTTP1
import os
import QuantumLeapKeychain
import Security
import XCTest

@testable import MudmouthCore

private final class CountingKeychainStore: KeychainStoring, Sendable {
    private let backing: InMemoryKeychainStore
    private let state: OSAllocatedUnfairLock<Int> = .init(initialState: 0)

    var isLocked: Bool {
        get { backing.isLocked }
        set { backing.isLocked = newValue }
    }

    var storedKeys: Set<String> {
        backing.storedKeys
    }

    var setCount: Int {
        state.withLock({ $0 })
    }

    init(initialValues: [String: Data] = [:]) {
        backing = .init(initialValues: initialValues)
    }

    func data(forKey key: String) throws(KeychainError) -> Data? {
        try backing.data(forKey: key)
    }

    func set(_ value: Data, forKey key: String) throws(KeychainError) {
        try backing.set(value, forKey: key)
        state.withLock({ $0 += 1 })
    }

    func remove(_ key: String) throws(KeychainError) {
        try backing.remove(key)
    }
}

private struct FailingWriteKeychainStore: KeychainStoring, Sendable {
    let writeError: KeychainError

    func data(forKey key: String) throws(KeychainError) -> Data? {
        nil
    }

    func set(_ value: Data, forKey key: String) throws(KeychainError) {
        throw writeError
    }

    func remove(_ key: String) throws(KeychainError) {}
}

internal final class MudmouthServerTests: XCTestCase {
    // MARK: - Certificate

    func testCertificateResponseIsComplete() throws {
        let channel: EmbeddedChannel = .init(handler: CertificateHandler(pemString: "証明書"))
        try channel.writeInbound(HTTPServerRequestPart.head(.init(version: .http1_1, method: .GET, uri: "/")))
        try channel.writeInbound(HTTPServerRequestPart.end(nil))
        guard case .head(let head) = try channel.readOutbound(as: HTTPServerResponsePart.self),
            case .body(.byteBuffer(let body)) = try channel.readOutbound(as: HTTPServerResponsePart.self),
            case .end = try channel.readOutbound(as: HTTPServerResponsePart.self)
        else {
            XCTFail("Incomplete response")
            return
        }
        XCTAssertEqual(head.headers.first(name: "Content-Length"), "9")
        XCTAssertEqual(body.readableBytes, 9)
    }

    func testLockedStoreNeverRegeneratesCertificate() throws {
        let keychain: CountingKeychainStore = .init()
        keychain.isLocked = true
        let manager: CertificateManager = .init(keychain: keychain)
        XCTAssertThrowsError(try manager.load()) { error in
            XCTAssertEqual(error as? KeychainError, .locked)
        }
        XCTAssertEqual(keychain.setCount, 0)
        XCTAssertTrue(keychain.storedKeys.isEmpty)
        XCTAssertNil(manager.configuration)

        keychain.isLocked = false
        let generated: String = try manager.load().fingerprint
        XCTAssertEqual(keychain.setCount, 1)
        XCTAssertEqual(keychain.storedKeys, [CertificateKeychainStore.identifier])
        XCTAssertEqual(try CertificateManager(keychain: keychain).load().fingerprint, generated)
        XCTAssertEqual(keychain.setCount, 1)
    }

    func testMigratesSynchronizedConfigurationToPrimaryStore() throws {
        let original: Configuration = .default
        let encoded: Data = try JSONEncoder().encode(original)
        let primary: InMemoryKeychainStore = .init()
        let synchronized: InMemoryKeychainStore = .init(
            initialValues: [CertificateKeychainStore.identifier: encoded]
        )
        let store: CertificateKeychainStore = .init(primary: primary, synchronized: synchronized)
        let loaded: Configuration = try XCTUnwrap(try store.loadConfiguration())
        XCTAssertEqual(loaded.fingerprint, original.fingerprint)
        XCTAssertEqual(primary.storedKeys, [CertificateKeychainStore.identifier])
        XCTAssertTrue(synchronized.storedKeys.isEmpty)
    }

    func testLockedLegacyStoreBlocksRegenerationDuringMigration() {
        let primary: CountingKeychainStore = .init()
        let synchronized: InMemoryKeychainStore = .init()
        synchronized.isLocked = true
        let manager: CertificateManager = .init(keychain: primary, synchronizedKeychain: synchronized)
        XCTAssertThrowsError(try manager.load()) { error in
            XCTAssertEqual(error as? KeychainError, .locked)
        }
        XCTAssertEqual(primary.setCount, 0)
        XCTAssertTrue(primary.storedKeys.isEmpty)
        XCTAssertNil(manager.configuration)
    }

    func testMigrationPreservesLegacyCopyWhenPrimaryWriteFails() throws {
        let encoded: Data = try JSONEncoder().encode(Configuration.default)
        let synchronized: InMemoryKeychainStore = .init(
            initialValues: [CertificateKeychainStore.identifier: encoded]
        )
        let store: CertificateKeychainStore = .init(
            primary: FailingWriteKeychainStore(writeError: .locked),
            synchronized: synchronized
        )
        XCTAssertThrowsError(try store.loadConfiguration()) { error in
            XCTAssertEqual(error as? KeychainError, .locked)
        }
        XCTAssertEqual(synchronized.storedKeys, [CertificateKeychainStore.identifier])
    }

    func testSaveAndRemoveManagePrimaryAndSynchronizedStores() throws {
        let primary: InMemoryKeychainStore = .init()
        let synchronized: InMemoryKeychainStore = .init(
            initialValues: [CertificateKeychainStore.identifier: try JSONEncoder().encode(Configuration.default)]
        )
        let store: CertificateKeychainStore = .init(primary: primary, synchronized: synchronized)
        let updated: Configuration = .default
        try store.saveConfiguration(updated)
        XCTAssertEqual(primary.storedKeys, [CertificateKeychainStore.identifier])
        XCTAssertTrue(synchronized.storedKeys.isEmpty)
        XCTAssertEqual(try store.loadConfiguration()?.fingerprint, updated.fingerprint)

        try synchronized.set(try JSONEncoder().encode(Configuration.default), forKey: CertificateKeychainStore.identifier)
        try store.removeConfiguration()
        XCTAssertTrue(primary.storedKeys.isEmpty)
        XCTAssertTrue(synchronized.storedKeys.isEmpty)
    }

    func testLegacyInternetPasswordSelectorMatchesKeychainAccess() {
        let localSelector: [String: Any] = LegacyInternetPasswordStore(
            server: CertificateKeychainStore.service,
            synchronizable: false
        ).selector(forKey: CertificateKeychainStore.identifier)
        XCTAssertEqual(localSelector[kSecClass as String] as? String, kSecClassInternetPassword as String)
        XCTAssertEqual(localSelector[kSecAttrServer as String] as? String, "api.lp1.av5ja.srv.nintendo.net")
        XCTAssertEqual(localSelector[kSecAttrProtocol as String] as? String, kSecAttrProtocolHTTPS as String)
        XCTAssertEqual(
            localSelector[kSecAttrAuthenticationType as String] as? String,
            kSecAttrAuthenticationTypeDefault as String
        )
        XCTAssertEqual(localSelector[kSecAttrAccount as String] as? String, CertificateKeychainStore.identifier)
        XCTAssertEqual(localSelector[kSecAttrSynchronizable as String] as? Bool, false)

        let syncedSelector: [String: Any] = LegacyInternetPasswordStore(
            server: CertificateKeychainStore.service,
            synchronizable: true
        ).selector(forKey: CertificateKeychainStore.identifier)
        XCTAssertEqual(syncedSelector[kSecAttrSynchronizable as String] as? Bool, true)
    }

    // MARK: - Launch

    func testLaunchReportsBindFailure() async throws {
        let occupied: CertificateServer = .init(port: 0)
        try await occupied.start(pemString: "occupied").value
        let boundPort: Int? = await occupied.boundPort()
        let port: Int = try XCTUnwrap(boundPort)
        let manager: CertificateManager = .init(keychain: InMemoryKeychainStore(), server: .init(port: port))
        do {
            try await manager.launch().value
            XCTFail("The port is already in use")
        } catch {
            XCTAssertEqual(error as? MMError, .ServerUnavailable)
            XCTAssertEqual(error.localizedDescription, "Certificate server is unavailable")
        }
        // ポートが空けば同じインスタンスで起動できる
        _ = await occupied.stop().result
        try await manager.launch().value
        manager.shutdown()
    }

    func testLaunchThrowsWhenStoreIsLocked() {
        let keychain: InMemoryKeychainStore = .init()
        keychain.isLocked = true
        XCTAssertThrowsError(try CertificateManager(keychain: keychain, server: .init(port: 0)).launch()) { error in
            XCTAssertEqual(error as? KeychainError, .locked)
        }
    }

    // MARK: - Lifecycle

    func testServerStartAndStopAreIdempotent() async throws {
        let server: MITMServer = try .init(configuration: Configuration.default.generate(), port: 0)
        try await server.start()
        let port: Int? = await server.boundPort()
        XCTAssertNotNil(port)
        try await server.start()
        let samePort: Int? = await server.boundPort()
        XCTAssertEqual(samePort, port)
        await server.stop()
        await server.stop()
        let stoppedPort: Int? = await server.boundPort()
        XCTAssertNil(stoppedPort)
        do {
            try await server.start()
            XCTFail("A stopped server must not restart")
        } catch {
            XCTAssertEqual(error as? LoopbackServerError, .invalidated)
        }
    }

    func testBindFailureCanBeRetried() async throws {
        let first: CertificateServer = .init(port: 0)
        try await first.start(pemString: "first").value
        let boundPort: Int? = await first.boundPort()
        let port: Int = try XCTUnwrap(boundPort)
        let second: CertificateServer = .init(port: port)
        do {
            try await second.start(pemString: "second").value
            XCTFail("The port is already in use")
        } catch {
            XCTAssertTrue(error is IOError)
        }
        first.stop()
        _ = await first.boundPort()
        try await second.start(pemString: "second").value
        // 停止直後の再起動でもポートを取り合わない
        second.stop()
        try await second.start(pemString: "second").value
        _ = await second.stop().result
    }
}
