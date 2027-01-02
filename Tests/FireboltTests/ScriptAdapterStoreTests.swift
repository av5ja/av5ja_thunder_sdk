//
//  ScriptAdapterStoreTests.swift
//  FireboltTests
//
//  Created by tkgstrator on 2027/01/02.
//  Copyright © 2027 Magi, Corporation. All rights reserved.
//

import CryptoKit
@testable import Firebolt
import Foundation
import Mudmouth
import Thunder
import XCTest

private struct Rejection<Input> {
    let name: String
    let fault: ScriptAdapterFault
    let input: Input

    init(_ name: String, _ fault: ScriptAdapterFault, _ input: Input) {
        self.name = name
        self.fault = fault
        self.input = input
    }
}

internal final class ScriptAdapterStoreTests: XCTestCase {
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

    // MARK: - Signature

    func testCrossLanguageSignatureVector() throws {
        let script: Data = .init("globalThis.SplatNet3Adapter = Object.freeze({});\n".utf8)
        let signature = "MWtihy3VhzZsoLHZH3ccJlRrN1/1Yp6lRC7LQx6WHiWKR5iSxAJpFbNiuA5XT2vKE3c5N0oC/GkNQHhzyMRUCQ=="
        let manifest: ScriptAdapterManifest = .init(
            manifestVersion: 1,
            keyId: "k1",
            publishedAt: "2027-01-02T00:00:00Z",
            schemaVersion: 1,
            version: "1.1.0",
            minSDKVersion: "1.0.0",
            scriptSHA256: "168fb433615c1e36afe94f00da848a9dde74f635d2eca08dad2e3421df95829b",
            scriptSize: 49,
            scriptURL: "https://api.splatnet3.com/v3/adapter/v1/1.1.0/splatnet3-adapter.js",
            signature: signature
        )
        let payload: Data = try manifest.canonicalSigningPayload()
        let key: Curve25519.Signing.PublicKey = try .init(rawRepresentation: XCTUnwrap(Data(base64Encoded: AdapterSandbox.publicKeyBase64)))
        XCTAssertTrue(try key.isValidSignature(XCTUnwrap(Data(base64Encoded: signature)), for: payload))
        XCTAssertTrue(String(data: payload, encoding: .utf8)?.hasPrefix("splatnet3-adapter-manifest-v1\nmanifestVersion=1\nkeyId=k1\n") ?? false)
        let verifier: ScriptAdapterVerifier = try .init(
            pinnedKeys: [.init(id: "k1", rawPublicKeyBase64: AdapterSandbox.publicKeyBase64)],
            sdkVersion: Firebolt.sdkVersion,
            manifestURL: XCTUnwrap(URL(string: AdapterSandbox.manifestURLString))
        )
        XCTAssertEqual(try verifier.verify(manifest).version, SemVer("1.1.0"))
        XCTAssertNoThrow(try verifier.verify(script, manifest: manifest))
        XCTAssertThrowsError(try verifier.verify(script + Data([0x0A]), manifest: manifest))
    }

    // MARK: - Install and cold load

    func testInstallRoundTripsThroughAtomicEnvelopeExcludedFromBackup() async throws {
        let script: Data = try publish("1.1.0")
        let outcome: AdapterRefreshOutcome = try await sandbox.store().refreshIfNeeded()
        XCTAssertEqual(outcome, .updated)

        let envelope: AdapterEnvelope = try JSONDecoder().decode(AdapterEnvelope.self, from: Data(contentsOf: sandbox.envelopeURL))
        XCTAssertEqual(Data(base64Encoded: envelope.scriptBase64), script)
        XCTAssertEqual(envelope.manifest.version, "1.1.0")
        for url in [sandbox.envelopeURL, sandbox.cacheDirectory] {
            var url: URL = url
            url.removeAllCachedResourceValues()
            XCTAssertTrue(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup ?? false, url.lastPathComponent)
        }
        let cold: AdapterGeneration = try await sandbox.store().currentGeneration()
        XCTAssertEqual(cold.source, .cached)
        XCTAssertEqual(cold.scriptData, script)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sandbox.markerURL.path))
        XCTAssertTrue(server.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
    }

    func testFutureTimestampsAreTreatedAsExpired() async throws {
        try publish("1.1.0")
        let store: ScriptAdapterStore = try sandbox.store()
        var outcomes: [AdapterRefreshOutcome] = []
        await outcomes.append(store.refreshIfNeeded())
        await outcomes.append(store.refreshIfNeeded())
        await outcomes.append(store.forceRefreshIfAllowed())
        await outcomes.append(store.forceRefreshIfAllowed())
        XCTAssertEqual(outcomes, [.updated, .throttled, .upToDate, .throttled])

        // 時計が戻されると、記録された時刻は未来になる
        sandbox.clock.withValue { $0 -= 1_000_000 }
        let passive: AdapterRefreshOutcome = await store.refreshIfNeeded()
        XCTAssertEqual(passive, .upToDate)
        let forced: AdapterRefreshOutcome = await store.forceRefreshIfAllowed()
        XCTAssertEqual(forced, .upToDate)
        XCTAssertEqual(try sandbox.state().lastCheckedAt, sandbox.clock.withValue { $0 })
    }

    func testEvictionPreservesVersionFloorAndQuarantine() async throws {
        try publish("1.2.0")
        let store: ScriptAdapterStore = try sandbox.store()
        let installed: AdapterRefreshOutcome = await store.refreshIfNeeded()
        XCTAssertEqual(installed, .updated)
        let blocked: String = .init(repeating: "c", count: 64)
        await store.quarantine(blocked)
        try FileManager.default.removeItem(at: sandbox.cacheDirectory)

        let next: ScriptAdapterStore = try sandbox.store()
        sandbox.clock.withValue { $0 += 90_000 }
        // 下限と同じバージョンは、削除されたキャッシュに再取得しない
        var outcome: AdapterRefreshOutcome = await next.refreshIfNeeded()
        XCTAssertEqual(outcome, .upToDate)
        try publish("1.1.0")
        sandbox.clock.withValue { $0 += 90_000 }
        outcome = await next.refreshIfNeeded()
        XCTAssertEqual(outcome, .upToDate)
        let current: AdapterGeneration = try await next.currentGeneration()
        XCTAssertEqual(current.source, .bundled)
        XCTAssertEqual(try sandbox.state().highestAcceptedVersion, "1.2.0")
        XCTAssertEqual(try sandbox.state().quarantinedSHAs, [blocked])
        XCTAssertFalse(FileManager.default.fileExists(atPath: sandbox.envelopeURL.path))
    }

    func testTamperedEnvelopeIsEvictedOnColdLoad() async throws {
        try publish("1.1.0")
        let installed: AdapterRefreshOutcome = try await sandbox.store().refreshIfNeeded()
        XCTAssertEqual(installed, .updated)
        let text: String = try .init(contentsOf: sandbox.envelopeURL, encoding: .utf8)
        let tampered: String = text.replacingOccurrences(of: "\"scriptBase64\":\"", with: "\"scriptBase64\":\"AAAA")
        XCTAssertNotEqual(tampered, text)
        try tampered.write(to: sandbox.envelopeURL, atomically: true, encoding: .utf8)
        let current: AdapterGeneration = try await sandbox.store().currentGeneration()
        XCTAssertEqual(current.source, .bundled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sandbox.envelopeURL.path))
        XCTAssertEqual(try sandbox.state().highestAcceptedVersion, "1.1.0")
    }

    func testRejectsDowngradeAndSameVersionWithDifferentScript() async throws {
        try publish("1.2.0")
        let store: ScriptAdapterStore = try sandbox.store()
        var outcome: AdapterRefreshOutcome = await store.refreshIfNeeded()
        XCTAssertEqual(outcome, .updated)
        let installed: AdapterGeneration = try await store.currentGeneration()

        try publish("1.2.0", script: AdapterRelease.script("1.2.0") + Data("\n".utf8))
        outcome = await store.forceRefreshIfAllowed()
        XCTAssertEqual(outcome, .failed(.versionRejected))
        try publish("1.1.0")
        sandbox.clock.withValue { $0 += 90_000 }
        outcome = await store.forceRefreshIfAllowed()
        XCTAssertEqual(outcome, .upToDate)
        let current: AdapterGeneration = try await store.currentGeneration()
        XCTAssertEqual(current, installed)
    }

    // MARK: - Rejections

    func testRejectsInvalidManifests() async throws {
        let script: Data = try AdapterRelease.script("1.1.0")
        let base: AdapterRelease = .init(version: "1.1.0", script: script)
        let cases: [Rejection < (inout AdapterRelease) -> Void>] = [
            .init("signature", .invalidSignature) { $0.isSignatureTampered = true },
            .init("manifestVersion", .invalidManifest) { $0.manifestVersion = 2 },
            .init("schemaVersion", .invalidManifest) { $0.schemaVersion = 2 },
            .init("minSDKVersion", .invalidManifest) { $0.minSDKVersion = "1.0.1" },
            .init("http", .invalidManifest) { $0.scriptURL = "http://api.splatnet3.com/a.js" },
            .init("cross origin", .invalidManifest) { $0.scriptURL = "https://evil.example/a.js" },
            .init("port", .invalidManifest) { $0.scriptURL = "https://api.splatnet3.com:444/a.js" },
            .init("userinfo", .invalidManifest) { $0.scriptURL = "https://u@api.splatnet3.com/a.js" },
        ]
        for rejection in cases {
            var release: AdapterRelease = base
            rejection.input(&release)
            try await assertRejected(rejection.fault, rejection.name) { try release.publish(to: $0) }
        }
    }

    func testRejectsHTTPManifestURL() async throws {
        var configuration: ScriptAdapterStore.Configuration = try sandbox.configuration()
        let url: URL = try XCTUnwrap(URL(string: "http://api.splatnet3.com\(AdapterSandbox.manifestPath)"))
        configuration.manifestURL = { url }
        try publish("1.1.0")
        let outcome: AdapterRefreshOutcome = await ScriptAdapterStore(configuration: configuration).refreshIfNeeded()
        XCTAssertEqual(outcome, .failed(.invalidManifest))
        XCTAssertTrue(server.requests.isEmpty)
    }

    func testRejectsTransportViolations() async throws {
        let release: AdapterRelease = try .init(version: "1.1.0", script: AdapterRelease.script("1.1.0"))
        let manifest: Data = try JSONEncoder().encode(release.manifest())
        let path: String = AdapterSandbox.manifestPath

        try await assertRejected(.transportFailed, "html") { server in
            server.set(path, manifest, headers: ["Content-Type": "text/html"])
        }
        try await assertRejected(.transportFailed, "redirect") { server in
            server.set(path, manifest, status: 302, headers: ["Location": "https://api.splatnet3.com/docs"])
            server.set("/docs", manifest)
        }
        XCTAssertFalse(server.paths.contains("/docs"))
        try await assertRejected(.transportFailed, "not found") { _ in }
        try await assertRejected(.payloadTooLarge, "manifest stream") { $0.set(path, Data(count: 16_385)) }
        try await assertRejected(.payloadTooLarge, "content length") { server in
            server.set(path, Data(count: 1), headers: ["Content-Type": "application/json", "Content-Length": "99999999"])
        }
        try await assertRejected(.payloadTooLarge, "script stream") { server in
            try release.publish(to: server)
            server.set(release.scriptPath, Data(count: 262_145), headers: ["Content-Type": "text/javascript"])
        }
        try await assertRejected(.invalidSignature, "script bytes") { server in
            try release.publish(to: server)
            server.set(release.scriptPath, release.script.dropLast() + Data("x".utf8), headers: ["Content-Type": "text/javascript"])
        }
    }

    func testRejectsScriptsThatFailPreActivationValidation() async throws {
        let cases: [Rejection<Data>] = try [
            .init("adapterVersion", .invalidManifest, AdapterRelease.script("1.1.1")),
            .init("unknown query", .invalidOutput, AdapterRelease.script("1.1.0", replacing: [("WeaponRecordQuery: \"", "UnknownQuery: \"")])),
            .init("query hash", .invalidOutput, AdapterRelease.script("1.1.0", replacing: [("56f989a59643", "ZZf989a59643")])),
            .init("golden", .validationFailed, AdapterRelease.script("1.1.0", replacing: [("1732584193", "1732584192")])),
        ]
        for rejection in cases {
            try await assertRejected(rejection.fault, rejection.name) { server in
                try AdapterRelease(version: "1.1.0", script: rejection.input).publish(to: server)
            }
        }
    }

    // MARK: - Sign out

    func testSignOutDoesNotTouchAdapterStateOrCancelItsRequests() async throws {
        XCTAssertNotEqual(KeychainSecurityStateStore.key, KeychainCredentialStore.credentialKey)
        try publish("1.1.0")
        let store: ScriptAdapterStore = try sandbox.store()
        let credentials: MemoryStore = try .init(Self.credential("token"))
        let firebolt: Firebolt = Self.firebolt(store: credentials, adapterEngine: .init(store: store))
        let respond: StubURLProtocol.Handler = try XCTUnwrap(StubURLProtocol.handler)
        // ダウンロードの途中でサインアウトする
        StubURLProtocol.handler = { request in
            try? firebolt.signOut()
            return respond(request)
        }
        let outcome: AdapterRefreshOutcome = await store.refreshIfNeeded()
        XCTAssertEqual(outcome, .updated)
        XCTAssertNil(credentials.credential)
        let state: AdapterSecurityState = try sandbox.state()
        try firebolt.signOut()
        XCTAssertEqual(try sandbox.state(), state)
        XCTAssertEqual(state.highestAcceptedVersion, "1.1.0")
        XCTAssertTrue(FileManager.default.fileExists(atPath: sandbox.envelopeURL.path))
        let current: AdapterGeneration = try await store.currentGeneration()
        XCTAssertEqual(current.source, .cached)
    }

    // MARK: - Helpers

    @discardableResult
    private func publish(_ version: String, script: Data? = nil) throws -> Data {
        let script: Data = try script ?? AdapterRelease.script(version)
        try AdapterRelease(version: version, script: script).publish(to: server)
        return script
    }

    /// 毎回新しい環境で更新し、拒否されて同梱版のままになることを確認する
    private func assertRejected(
        _ fault: ScriptAdapterFault,
        _ name: String,
        line: UInt = #line,
        arrange: (StubServer) throws -> Void
    ) async throws {
        let sandbox: AdapterSandbox = .init()
        defer { sandbox.remove() }
        server.reset()
        try arrange(server)
        let store: ScriptAdapterStore = try sandbox.store()
        let outcome: AdapterRefreshOutcome = await store.refreshIfNeeded()
        XCTAssertEqual(outcome, .failed(fault), name, line: line)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sandbox.envelopeURL.path), name, line: line)
        let current: AdapterGeneration = try await store.currentGeneration()
        XCTAssertEqual(current.source, .bundled, name, line: line)
    }
}

// MARK: - Production keys

internal extension ScriptAdapterStoreTests {
    func testProductionKeysNeverContainThePublicTestKey() {
        XCTAssertTrue(PinnedKey.production.contains { $0.id == "prod-2027-01" })
        XCTAssertFalse(PinnedKey.production.contains { $0.rawPublicKeyBase64 == AdapterSandbox.publicKeyBase64 })
    }

    func testEmptyPinnedKeysDisableRemoteUpdates() async throws {
        var configuration: ScriptAdapterStore.Configuration = try sandbox.configuration()
        configuration.pinnedKeys = []
        try publish("1.1.0")
        let outcome: AdapterRefreshOutcome = await ScriptAdapterStore(configuration: configuration).refreshIfNeeded()
        XCTAssertEqual(outcome, .disabled)
        XCTAssertTrue(server.requests.isEmpty)
    }

    func testPublishedReleaseVerifiesAgainstProductionKeys() throws {
        let directory: URL = .init(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("dist/adapter/v1", isDirectory: true)
        let manifestFile: URL = directory.appendingPathComponent("manifest.json", isDirectory: false)
        let scriptFile: URL = directory.appendingPathComponent("splatnet3-adapter.js", isDirectory: false)
        try XCTSkipUnless(
            [manifestFile, scriptFile].allSatisfy { FileManager.default.fileExists(atPath: $0.path) },
            "dist/adapter/v1 has not been published"
        )
        let manifest: ScriptAdapterManifest = try JSONDecoder().decode(ScriptAdapterManifest.self, from: Data(contentsOf: manifestFile))
        let verifier: ScriptAdapterVerifier = .init(
            pinnedKeys: PinnedKey.production,
            sdkVersion: Firebolt.sdkVersion,
            manifestURL: ThunderEndpoint.defaultAdapterManifestURL
        )
        XCTAssertNoThrow(try verifier.verify(manifest))
        XCTAssertNoThrow(try verifier.verify(Data(contentsOf: scriptFile), manifest: manifest))
    }
}
