import Foundation
import NIO
import NIOHTTP1
import XCTest

@testable import MudmouthCore

private final class MemoryStore: ConfigurationStoring {
    struct LockedError: Error {}

    var configuration: Configuration?
    var isLocked = false
    private(set) var saveCount = 0

    func loadConfiguration() throws -> Configuration? {
        if isLocked {
            throw LockedError()
        }
        return configuration
    }

    func saveConfiguration(_ configuration: Configuration) throws {
        saveCount += 1
        self.configuration = configuration
    }

    func removeConfiguration() throws {
        configuration = nil
    }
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
        let store: MemoryStore = .init()
        store.isLocked = true
        let manager: CertificateManager = .init(store: store)
        XCTAssertThrowsError(try manager.load())
        XCTAssertEqual(store.saveCount, 0)
        XCTAssertNil(manager.configuration)

        store.isLocked = false
        let generated: String = try manager.load().fingerprint
        XCTAssertEqual(store.saveCount, 1)
        XCTAssertEqual(try CertificateManager(store: store).load().fingerprint, generated)
        XCTAssertEqual(store.saveCount, 1)
    }

    // MARK: - Launch

    func testLaunchReportsBindFailure() async throws {
        let occupied: CertificateServer = .init(port: 0)
        try await occupied.start(pemString: "occupied").value
        let boundPort: Int? = await occupied.boundPort()
        let port: Int = try XCTUnwrap(boundPort)
        let manager: CertificateManager = .init(store: MemoryStore(), server: .init(port: port))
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
        let store: MemoryStore = .init()
        store.isLocked = true
        XCTAssertThrowsError(try CertificateManager(store: store, server: .init(port: 0)).launch())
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
