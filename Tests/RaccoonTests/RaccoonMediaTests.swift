//
//  RaccoonMediaTests.swift
//  RaccoonTests
//
//  Created by tkgstrator
//

@testable import Raccoon
import Thunder
import XCTest

internal final class RaccoonMediaTests: XCTestCase {
    private struct Asset {
        let name: String
        let id: String
        let rawValue: String
        let path: String
        let assetURL: URL
        let fileExtension: String
        let remoteHost: String
    }

    private static let splatNet2Host: String = "app.splatoon2.nintendo.net"
    private static let splatNet3Host: String = "api.lp1.av5ja.srv.nintendo.net"

    private static var assets: [Asset] {
        [
            entries(of: Media.SP2.WOFF.self, fileExtension: "woff2", host: splatNet2Host),
            entries(of: Media.SP2.PNG.self, fileExtension: "png", host: splatNet2Host),
            entries(of: Media.SP3.JPG.self, fileExtension: "jpg", host: splatNet3Host),
            entries(of: Media.SP3.PNG.self, fileExtension: "png", host: splatNet3Host),
            entries(of: Media.SP3.SVG.self, fileExtension: "svg", host: splatNet3Host),
            entries(of: Media.SP3.WOFF.self, fileExtension: "woff", host: splatNet3Host),
            entries(of: Media.SP3.WOFF2.self, fileExtension: "woff2", host: splatNet3Host),
        ].flatMap { $0 }
    }

    // swiftlint:disable:next implicitly_unwrapped_optional
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        StubURLProtocol.state.withLock { $0 = .init() }
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        directory = nil
        super.tearDown()
    }

    private static func entries(of type: (some StaticMedia).Type, fileExtension: String, host: String) -> [Asset] {
        type.allCases.map { value in
            Asset(
                name: "\(type).\(value.rawValue)",
                id: value.id as? String ?? "",
                rawValue: value.rawValue,
                path: value.path,
                assetURL: value.assetURL,
                fileExtension: fileExtension,
                remoteHost: host
            )
        }
    }

    // MARK: - Media

    func testRawValuesArePlainFileNames() {
        let allowed: CharacterSet = .init(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        for asset in Self.assets {
            XCTAssertFalse(asset.rawValue.isEmpty, asset.name)
            XCTAssertTrue(allowed.isSuperset(of: .init(charactersIn: asset.rawValue)), asset.name)
            XCTAssertFalse(asset.rawValue.hasPrefix("."), asset.name)
            XCTAssertFalse(asset.rawValue.contains(".."), asset.name)
            XCTAssertEqual(URL(fileURLWithPath: asset.rawValue).pathExtension, asset.fileExtension, asset.name)
        }
    }

    func testDirectoryPathsHaveNoTraversalSegments() {
        for asset in Self.assets {
            let segments: [String] = asset.path.components(separatedBy: "/")
            XCTAssertFalse(segments.contains(where: { ["", ".", ".."].contains($0) }), asset.name)
        }
    }

    func testIdentifiersAndAssetPathsAreUnique() {
        let assets: [Asset] = Self.assets
        for asset in assets {
            XCTAssertEqual(asset.id, asset.rawValue, asset.name)
        }
        XCTAssertEqual(Set(assets.map(\.assetURL.path)).count, assets.count)
    }

    /// `allCases`を手で列挙している型は、ケースの追加漏れがないことを件数で確認する
    func testHandWrittenAllCasesAreComplete() {
        XCTAssertEqual(Media.SP2.PNG.allCases.count, 7)
        XCTAssertEqual(Media.SP3.SVG.allCases.count, 65)
        XCTAssertFalse(Media.SP2.WOFF.allCases.isEmpty)
        XCTAssertFalse(Media.SP3.JPG.allCases.isEmpty)
        XCTAssertFalse(Media.SP3.PNG.allCases.isEmpty)
        XCTAssertFalse(Media.SP3.WOFF.allCases.isEmpty)
        XCTAssertFalse(Media.SP3.WOFF2.allCases.isEmpty)
    }

    // MARK: - StaticMedia

    func testAssetURLsAreFileURLsInsideCacheDirectory() {
        let root: String = AssetCache.directory.path
        for asset in Self.assets {
            XCTAssertTrue(asset.assetURL.isFileURL, asset.name)
            XCTAssertEqual(asset.assetURL.scheme, "file", asset.name)
            XCTAssertTrue((asset.assetURL.host ?? "").isEmpty, asset.name)
            XCTAssertEqual(asset.assetURL.path, "\(root)/\(asset.path)/\(asset.rawValue)", asset.name)
            XCTAssertFalse(asset.assetURL.pathComponents.contains(".."), asset.name)
        }
    }

    /// 配信元のURLから決まる保存先と、読み込みに使うURLが一致すること
    func testRemoteURLsAreHTTPSAndMapToAssetURLs() throws {
        for asset in Self.assets {
            let url: URL = try XCTUnwrap(URL(string: "https://\(asset.remoteHost)/\(asset.path)/\(asset.rawValue)"), asset.name)
            XCTAssertEqual(url.scheme, "https", asset.name)
            XCTAssertEqual(url.host, asset.remoteHost, asset.name)
            XCTAssertEqual(url.assetPath, "\(asset.path)/\(asset.rawValue)", asset.name)
            XCTAssertEqual(url.assetFileURL(in: AssetCache.directory)?.path, asset.assetURL.path, asset.name)
        }
    }

    private func assertRawValueRoundTrip<T: StaticMedia>(_ type: T.Type) {
        for value in type.allCases {
            XCTAssertEqual(T(rawValue: value.rawValue)?.rawValue, value.rawValue, "\(type)")
        }
        for unknown in ["", "unknown", "../logo.png"] {
            XCTAssertNil(T(rawValue: unknown), "\(type): \(unknown)")
        }
    }

    func testRawValueInitializerRoundTrips() {
        assertRawValueRoundTrip(Media.SP2.WOFF.self)
        assertRawValueRoundTrip(Media.SP2.PNG.self)
        assertRawValueRoundTrip(Media.SP3.JPG.self)
        assertRawValueRoundTrip(Media.SP3.PNG.self)
        assertRawValueRoundTrip(Media.SP3.SVG.self)
        assertRawValueRoundTrip(Media.SP3.WOFF.self)
        assertRawValueRoundTrip(Media.SP3.WOFF2.self)
    }

    // MARK: - AssetDownloader

    private func makeURL(_ path: String) throws -> URL {
        try XCTUnwrap(URL(string: "https://example.com\(path)"))
    }

    private func stub(_ url: URL, _ stub: StubURLProtocol.Stub = .init()) {
        StubURLProtocol.state.withLock { $0.stubs[url] = stub }
    }

    private func makeDownloader() -> AssetDownloader {
        .init(directory: directory, session: StubURLProtocol.makeSession())
    }

    /// 保存先に作られたファイルやフォルダの一覧
    private func storedItems() -> [String] {
        ((try? FileManager.default.subpathsOfDirectory(atPath: directory.path)) ?? []).sorted()
    }

    private var requestedURLs: [URL] {
        StubURLProtocol.state.withLock(\.requestedURLs)
    }

    private func assertRejected(
        _ response: StubURLProtocol.Stub,
        with expected: (URL) -> AssetDownloader.DownloadError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let url: URL = try makeURL("/images/\(UUID().uuidString).png")
        stub(url, response)
        let failures: [AssetDownloader.Failure] = try await makeDownloader().store([url])
        XCTAssertEqual(failures.map(\.url), [url], file: file, line: line)
        XCTAssertEqual(failures.first?.error as? AssetDownloader.DownloadError, expected(url), file: file, line: line)
        XCTAssertEqual(storedItems(), [], file: file, line: line)
    }

    func testRejectsErrorStatusWithoutWriting() async throws {
        for statusCode in [404, 500] {
            try await assertRejected(.init(statusCode: statusCode), with: { .unacceptableStatus(statusCode, $0) })
        }
    }

    func testRejectsHTMLPageWithoutWriting() async throws {
        let body: Data = .init("<!DOCTYPE html><html><body>Not Found</body></html>".utf8)
        for mimeType in ["text/html", "text/html; charset=utf-8"] {
            try await assertRejected(.init(mimeType: mimeType, body: body), with: { .unacceptableContent($0) })
        }
    }

    /// Content-Typeが偽装されていても本文がHTMLなら保存しない
    func testRejectsHTMLBodyWithMislabeledContentType() async throws {
        let body: Data = .init("<!DOCTYPE html><html><body>Not Found</body></html>".utf8)
        try await assertRejected(.init(mimeType: "image/png", body: body), with: { .unacceptableContent($0) })
    }

    func testRejectsBOMPrefixedHTMLBody() async throws {
        let doctypeBody = Data([0xEF, 0xBB, 0xBF]) + Data("  \n<!DOCTYPE html><html><body>Not Found</body></html>".utf8)
        let htmlBody = Data([0xEF, 0xBB, 0xBF]) + Data("<html><body>Not Found</body></html>".utf8)
        for body in [doctypeBody, htmlBody] {
            try await assertRejected(.init(mimeType: "image/png", body: body), with: { .unacceptableContent($0) })
        }
    }

    func testRejectsHTMLBodyWithSplitMultibytePrefix() async throws {
        let body: Data = .init(("<!DOCTYPE html><title>aa" + String(repeating: "あ", count: 40) + "</title>").utf8)
        XCTAssertNil(String(data: body.prefix(128), encoding: .utf8))
        try await assertRejected(.init(mimeType: "image/png", body: body), with: { .unacceptableContent($0) })
    }

    func testRejectsEmptyResponseWithoutWriting() async throws {
        try await assertRejected(.init(body: .init()), with: { .unacceptableContent($0) })
    }

    /// 失敗が先に並んでいても、同時接続数を超える残りのURLが全て保存されること
    func testPartialFailureStillStoresEveryValidURL() async throws {
        let missing: URL = try makeURL("/images/missing.png")
        let broken: URL = try makeURL("/images/broken.png")
        let page: URL = try makeURL("/images/page.png")
        let empty: URL = try makeURL("/images/empty.png")
        let offline: URL = try makeURL("/images/offline.png")
        stub(missing, .init(statusCode: 404))
        stub(broken, .init(statusCode: 500))
        stub(page, .init(mimeType: "text/html"))
        stub(empty, .init(body: .init()))
        let invalid: [URL] = [missing, broken, page, empty, offline]
        let names: [String] = (0 ..< AssetDownloader.maxConcurrentDownloads * 2).map { "valid-\($0).png" }
        let valid: [URL] = try names.map { try makeURL("/images/\($0)") }
        valid.forEach { stub($0) }

        let failures: [AssetDownloader.Failure] = try await makeDownloader().store(invalid + valid)

        XCTAssertEqual(failures.count, invalid.count)
        XCTAssertEqual(Set(failures.map(\.url)), Set(invalid))
        XCTAssertEqual(storedItems(), (["images"] + names.map { "images/\($0)" }).sorted())
        XCTAssertEqual(requestedURLs.count, invalid.count + valid.count)
    }

    /// `Raccoon.fetch`は失敗をエラーとして送出する。保存先が不正なURLなら通信は発生しない
    func testFetchThrowsFirstFailure() async throws {
        let url: URL = try makeURL("/images/%2E%2E/unsafe.png")
        do {
            try await Raccoon.fetch(urls: [url])
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? AssetDownloader.DownloadError, .unsafePath(url))
        }
    }

    func testDuplicateURLsInOneBatchRequestOnce() async throws {
        let url: URL = try makeURL("/images/logo.png")
        stub(url)
        let count: Int = AssetDownloader.maxConcurrentDownloads * 2
        let failures: [AssetDownloader.Failure] = try await makeDownloader().store(.init(repeating: url, count: count))
        XCTAssertTrue(failures.isEmpty)
        XCTAssertEqual(requestedURLs, [url])
        XCTAssertEqual(storedItems(), ["images", "images/logo.png"])
    }

    func testDuplicateFailingURLsAreReportedOnce() async throws {
        let url: URL = try makeURL("/images/missing.png")
        stub(url, .init(statusCode: 404))
        let failures: [AssetDownloader.Failure] = try await makeDownloader().store([url, url, url])
        XCTAssertEqual(failures.map(\.url), [url])
        XCTAssertEqual(requestedURLs, [url])
        XCTAssertEqual(storedItems(), [])
    }

    func testErrorDescriptionsIdentifyURLAndStatus() throws {
        let url: URL = try makeURL("/images/logo.png")
        let errors: [AssetDownloader.DownloadError] = [.unsafePath(url), .unacceptableStatus(503, url), .unacceptableContent(url)]
        for error in errors {
            XCTAssertTrue(error.localizedDescription.contains(url.absoluteString), error.localizedDescription)
        }
        XCTAssertTrue(AssetDownloader.DownloadError.unacceptableStatus(503, url).localizedDescription.contains("503"))
    }
}
