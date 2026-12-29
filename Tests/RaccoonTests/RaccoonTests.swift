@testable import Raccoon
import Thunder
import XCTest

internal final class RaccoonTests: XCTestCase {
    private let host: String = "https://example.com"
    private let sha256: String = .init(repeating: "0123456789abcdef", count: 4)
    // swiftlint:disable:next implicitly_unwrapped_optional
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        StubURLProtocol.state.withLock({ $0 = .init() })
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        directory = nil
        super.tearDown()
    }

    private func makeURL(_ path: String) throws -> URL {
        try XCTUnwrap(URL(string: "\(host)\(path)"))
    }

    // MARK: - Asset path

    func testAssetPathNormalization() throws {
        let paths: [String: String] = [
            "/static/media/logo.png": "static/media/logo.png",
            "/static/media/logo.a1b2c3d4.png": "static/media/logo.png",
            "/static/media/logo.png?width=100#top": "static/media/logo.png",
            "/fonts/bundled/ab3ec448c2439eaed33fcf7f31b70b33.woff2": "fonts/bundled/ab3ec448c2439eaed33fcf7f31b70b33.woff2",
            "/images/icon.83f879de153b7078c66db384c251d126.png": "images/work.png",
            "/stage/\(sha256)_0.png": "stage/\(sha256).png",
            "/logo.png": "logo.png",
            "/a%20b/logo.png": "a b/logo.png",
        ]
        for (path, expected) in paths {
            XCTAssertEqual(try makeURL(path).assetPath, expected, path)
        }
    }

    func testAssetPathWithoutExtension() throws {
        XCTAssertEqual(try makeURL("/static/media/logo").assetPath, "static/media/logo")
        XCTAssertEqual(try makeURL("/static/media/logo.").assetPath, "static/media/logo")
        XCTAssertEqual(try makeURL("/stage/\(sha256)").assetPath, "stage/\(sha256)")
    }

    func testAssetPathWithMultipleDots() throws {
        XCTAssertEqual(try makeURL("/static/media/logo.a.b.c.png").assetPath, "static/media/logo.png")
        XCTAssertEqual(try makeURL("/static/media/logo..png").assetPath, "static/media/logo.png")
    }

    func testAssetPathRejectsUnsafeURLs() throws {
        let paths: [String] = [
            "",
            "/",
            "/static/media/",
            "/static//media/logo.png",
            "/static/../../logo.png",
            "/static/./logo.png",
            "/static/media/..",
            "/static/%2E%2E/%2e%2e/logo.png",
            "/static/..%2F..%2Flogo.png",
            "/static/media%2Flogo.png",
            "/static/logo%00.png",
            "/static/media/.png",
            "/static/media/...",
        ]
        for path in paths {
            let url: URL = try makeURL(path)
            XCTAssertNil(url.assetPath, path)
            XCTAssertNil(url.assetFileURL(in: directory), path)
        }
    }

    func testAssetFileURLStaysInsideDirectory() throws {
        let url: URL = try XCTUnwrap(try makeURL("/static/media/logo.a1b2c3d4.png").assetFileURL(in: directory))
        XCTAssertEqual(url.standardizedFileURL.path, "\(directory.standardizedFileURL.path)/static/media/logo.png")
    }

    // MARK: - Cache location

    func testAssetsAreStoredInCachesDirectory() throws {
        let caches: URL = try XCTUnwrap(FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first)
        XCTAssertTrue(AssetCache.directory.path.hasPrefix("\(caches.path)/"))
        XCTAssertEqual(
            Media.SP3.JPG.Visual.assetURL.path,
            "\(AssetCache.directory.path)/static/media/visual.jpg"
        )
        XCTAssertEqual(
            Media.SP2.WOFF.Splatfont1.assetURL.path,
            "\(AssetCache.directory.path)/fonts/bundled/0e12b13c359d4803021dc4e17cecc311.woff2"
        )
    }

    // MARK: - Download

    private func stub(_ url: URL, _ stub: StubURLProtocol.Stub = .init()) {
        StubURLProtocol.state.withLock({ $0.stubs[url] = stub })
    }

    private func makeDownloader() -> AssetDownloader {
        .init(directory: directory, session: StubURLProtocol.makeSession())
    }

    func testDownloadStoresOnlySuccessfulResponses() async throws {
        let success: URL = try makeURL("/images/success.png")
        let notFound: URL = try makeURL("/images/missing.png")
        let html: URL = try makeURL("/images/html.png")
        let empty: URL = try makeURL("/images/empty.png")
        let offline: URL = try makeURL("/images/offline.png")
        let unsafe: URL = try makeURL("/images/%2E%2E/unsafe.png")
        stub(success)
        stub(notFound, .init(statusCode: 404))
        stub(html, .init(mimeType: "text/html"))
        stub(empty, .init(body: .init()))

        let failures: [AssetDownloader.Failure] = try await makeDownloader()
            .store([success, notFound, html, empty, offline, unsafe])

        XCTAssertEqual(Set(failures.map(\.url)), [notFound, html, empty, offline, unsafe])
        XCTAssertEqual(
            failures.first(where: { $0.url == notFound })?.error as? AssetDownloader.DownloadError,
            .unacceptableStatus(404, notFound)
        )
        let files: [String] = try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("images").path)
        XCTAssertEqual(files, ["success.png"])
    }

    func testDownloadSkipsStoredAndDuplicatedAssets() async throws {
        let url: URL = try makeURL("/images/logo.a1b2c3d4.png")
        let duplicated: URL = try makeURL("/images/logo.png")
        stub(url)
        let downloader: AssetDownloader = makeDownloader()
        for _ in 0 ..< 2 {
            let failures: [AssetDownloader.Failure] = try await downloader.store([url, duplicated])
            XCTAssertTrue(failures.isEmpty)
        }
        XCTAssertEqual(StubURLProtocol.state.withLock(\.requestedURLs), [url])
    }

    func testDownloadLimitsConcurrency() async throws {
        let urls: [URL] = try (0 ..< 40).map({ try makeURL("/images/\($0).png") })
        urls.forEach({ stub($0) })
        let failures: [AssetDownloader.Failure] = try await makeDownloader().store(urls)
        XCTAssertTrue(failures.isEmpty)
        XCTAssertEqual(StubURLProtocol.state.withLock(\.requestedURLs.count), urls.count)
        XCTAssertLessThanOrEqual(StubURLProtocol.state.withLock(\.maxActive), AssetDownloader.maxConcurrentDownloads)
    }

    func testDownloadThrowsWhenCancelled() async throws {
        let urls: [URL] = try (0 ..< 40).map({ try makeURL("/images/\($0).png") })
        urls.forEach({ stub($0) })
        let downloader: AssetDownloader = makeDownloader()
        let task: Task<[AssetDownloader.Failure], any Error> = .init(operation: { try await downloader.store(urls) })
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    // MARK: - Font registration

    /// 完了するまで再開せず、完了後に再び呼ばれてもクラッシュしないこと
    func testFontRegistrationResumesOnce() async {
        let succeeded: Bool = await withCheckedContinuation({ continuation in
            let completion: FontRegistrationCompletion = .init(continuation: continuation)
            completion.handle(errorCount: 0, done: false)
            completion.handle(errorCount: 0, done: true)
            completion.handle(errorCount: 1, done: true)
        })
        XCTAssertTrue(succeeded)

        let failed: Bool = await withCheckedContinuation({ continuation in
            let completion: FontRegistrationCompletion = .init(continuation: continuation)
            completion.handle(errorCount: 1, done: false)
            completion.handle(errorCount: 0, done: true)
        })
        XCTAssertFalse(failed)
    }

    /// 完了前に解放されても`false`で一度だけ再開されること
    func testFontRegistrationResumesFalseOnDeinit() async {
        let dropped: Bool = await withCheckedContinuation({ continuation in
            let completion: FontRegistrationCompletion = .init(continuation: continuation)
            completion.handle(errorCount: 0, done: false)
        })
        XCTAssertFalse(dropped)
    }

    // MARK: - String

    /// UTF-16の長さが文字数と異なっていても、末尾まで検索できること
    func testCaptureHandlesNonBMPCharacters() {
        let value: String = "🦑🦑🦑🦑 static/media/logo.png"
        XCTAssertEqual(value.capture(pattern: #"static/media/[\w\-\/.]*"#), ["static/media/logo.png"])
        XCTAssertEqual(value.capture(pattern: #"media/([a-z]+)\.png"#, group: 1), "logo")
        XCTAssertEqual("👨‍👩‍👧‍👦a🦑b".capture(pattern: "a(.+)b", group: 1), "🦑")
    }

    /// マッチに参加しなかったグループは結果に含まれないこと
    func testCaptureSkipsUnmatchedOptionalGroups() {
        XCTAssertNil("b".capture(pattern: "(a)?b", group: 1))
        XCTAssertNil("b".capture(pattern: "(a)|(b)", group: 1))
        XCTAssertEqual("b".capture(pattern: "(a)|(b)", group: [0, 1, 2]), ["b", "b"])
    }

    func testCaptureIgnoresOutOfRangeGroups() {
        XCTAssertNil("abc".capture(pattern: "(b)", group: 2))
        XCTAssertNil("abc".capture(pattern: "(b)", group: -1))
        XCTAssertEqual("abc".capture(pattern: "(b)", group: [.min, 1, .max]), ["b"])
    }

    func testCaptureReturnsNothingWithoutMatch() {
        XCTAssertNil("abc".capture(pattern: "(z)", group: 1))
        XCTAssertTrue("abc".capture(pattern: "z").isEmpty)
        // 不正なパターン
        XCTAssertNil("abc".capture(pattern: "(", group: 0))
        XCTAssertTrue("abc".capture(pattern: "(").isEmpty)
    }

    /// 同じパターンを複数のスレッドから同時に使っても、結果が変わらないこと
    func testCaptureIsThreadSafe() {
        DispatchQueue.concurrentPerform(iterations: 256, execute: { iteration in
            let pattern: String = "key\(iteration % 8)=([0-9]+)"
            XCTAssertEqual("🦑key\(iteration % 8)=\(iteration)".capture(pattern: pattern, group: 1), "\(iteration)")
        })
    }

    // MARK: - Performance

    /// 長い文字列からの一括抽出と、短い文字列への繰り返しの抽出を計測する
    func testCapturePerformance() {
        let names: [String] = (0 ..< 1_000).map({ "image-\($0)" })
        let paths: [String] = names.map({ "static/media/\($0).png" })
        let script: String = paths.map({ "🦑\"\($0)\"" }).joined(separator: ",")
        var extractedPaths: [String] = []
        var extractedNames: [String] = []
        measure({
            extractedPaths = script.capture(pattern: #"static/media/[\w\-\/.]*"#)
            extractedNames = paths.compactMap({ $0.capture(pattern: #"(image-[0-9]+)\.png"#, group: 1) })
        })
        XCTAssertEqual(extractedPaths, paths)
        XCTAssertEqual(extractedNames, names)
    }
}
