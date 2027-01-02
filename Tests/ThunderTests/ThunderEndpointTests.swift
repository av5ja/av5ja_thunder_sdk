//
//  ThunderEndpointTests.swift
//  ThunderTests
//
//  Created by tkgstrator on 2026/12/30.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import Foundation
@testable import Thunder
import XCTest

internal final class ThunderEndpointTests: XCTestCase {
    override func setUp() {
        super.setUp()
        ThunderEndpoint.reset()
    }

    override func tearDown() {
        ThunderEndpoint.reset()
        super.tearDown()
    }

    func testDefaultURLs() {
        defer { ThunderEndpoint.reset() }
        XCTAssertEqual(ThunderEndpoint.defaultAPIBaseURL.absoluteString, "https://api.splatnet3.com")
        XCTAssertEqual(ThunderEndpoint.defaultStatsURL.absoluteString, "https://stats.splatnet3.com")
        XCTAssertEqual(ThunderEndpoint.apiBaseURL, ThunderEndpoint.defaultAPIBaseURL)
        XCTAssertEqual(ThunderEndpoint.statsURL, ThunderEndpoint.defaultStatsURL)
    }

    func testConfigureOverridesEndpointsAndResetRestoresDefaults() throws {
        defer { ThunderEndpoint.reset() }
        let customAPI: URL = try XCTUnwrap(URL(string: "https://staging-api.example.com"))
        let customStats: URL = try XCTUnwrap(URL(string: "https://staging-stats.example.com"))

        ThunderEndpoint.configure(apiBaseURL: customAPI, statsURL: customStats)
        XCTAssertEqual(ThunderEndpoint.apiBaseURL, customAPI)
        XCTAssertEqual(ThunderEndpoint.statsURL, customStats)

        ThunderEndpoint.reset()
        XCTAssertEqual(ThunderEndpoint.apiBaseURL, ThunderEndpoint.defaultAPIBaseURL)
        XCTAssertEqual(ThunderEndpoint.statsURL, ThunderEndpoint.defaultStatsURL)
    }

    func testPartialConfigurePreservesOtherOverride() throws {
        defer { ThunderEndpoint.reset() }
        let customAPI: URL = try XCTUnwrap(URL(string: "https://custom-api.example.com"))
        let customStats: URL = try XCTUnwrap(URL(string: "https://custom-stats.example.com"))

        ThunderEndpoint.configure(apiBaseURL: customAPI)
        XCTAssertEqual(ThunderEndpoint.apiBaseURL, customAPI)
        XCTAssertEqual(ThunderEndpoint.statsURL, ThunderEndpoint.defaultStatsURL)

        ThunderEndpoint.configure(statsURL: customStats)
        XCTAssertEqual(ThunderEndpoint.apiBaseURL, customAPI)
        XCTAssertEqual(ThunderEndpoint.statsURL, customStats)
    }

    func testInfoPlistResolutionAndPrecedence() throws {
        defer { ThunderEndpoint.reset() }
        let bundleURL: URL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ThunderEndpoint-\(UUID().uuidString).bundle", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: bundleURL) }

        let infoPlistURL: URL = bundleURL.appendingPathComponent("Contents/Info.plist", isDirectory: false)
        try FileManager.default.createDirectory(at: infoPlistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.example.ThunderEndpointTests",
            "CFBundleVersion": "1",
            ThunderEndpoint.apiBaseURLInfoKey: "https://plist-api.example.com",
            ThunderEndpoint.statsURLInfoKey: "http://localhost:8787",
        ]
        let plistData: Data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: infoPlistURL)

        let bundle: Bundle = try XCTUnwrap(Bundle(url: bundleURL))
        XCTAssertEqual(ThunderEndpoint.resolveAPIBaseURL(bundle: bundle).absoluteString, "https://plist-api.example.com")
        XCTAssertEqual(ThunderEndpoint.resolveStatsURL(bundle: bundle).absoluteString, "http://localhost:8787")

        let overrideAPI: URL = try XCTUnwrap(URL(string: "https://override-api.example.com"))
        ThunderEndpoint.configure(apiBaseURL: overrideAPI)
        XCTAssertEqual(ThunderEndpoint.resolveAPIBaseURL(bundle: bundle), overrideAPI)
        XCTAssertEqual(ThunderEndpoint.resolveStatsURL(bundle: bundle).absoluteString, "http://localhost:8787")

        ThunderEndpoint.reset()
        XCTAssertEqual(ThunderEndpoint.resolveAPIBaseURL(bundle: bundle).absoluteString, "https://plist-api.example.com")
    }

    func testAdapterManifestURLAcceptsOnlyPlainHTTPSOverrides() throws {
        XCTAssertEqual(
            ThunderEndpoint.defaultAdapterManifestURL.absoluteString,
            "https://raw.githubusercontent.com/av5ja/av5ja_thunder_sdk/master/dist/adapter/v1/manifest.json"
        )
        XCTAssertEqual(ThunderEndpoint.adapterManifestURL, ThunderEndpoint.defaultAdapterManifestURL)
        let rejected: [String] = [
            "http://adapter.example.com/manifest.json",
            "ftp://adapter.example.com/manifest.json",
            "https://user:password@adapter.example.com/manifest.json",
            "https://adapter.example.com/manifest.json#fragment",
            "/manifest.json",
        ]
        for value in rejected {
            try ThunderEndpoint.configure(adapterManifestURL: XCTUnwrap(URL(string: value)))
            XCTAssertEqual(ThunderEndpoint.adapterManifestURL, ThunderEndpoint.defaultAdapterManifestURL, value)
        }

        let override: URL = try XCTUnwrap(URL(string: "https://adapter.example.com/manifest.json"))
        ThunderEndpoint.configure(adapterManifestURL: override)
        XCTAssertEqual(ThunderEndpoint.adapterManifestURL, override)
        ThunderEndpoint.configure()
        XCTAssertEqual(ThunderEndpoint.adapterManifestURL, override)
        ThunderEndpoint.reset()
        XCTAssertEqual(ThunderEndpoint.adapterManifestURL, ThunderEndpoint.defaultAdapterManifestURL)
    }

    func testAllowedAdapterURLIsPinnedToManifestOrigin() throws {
        let manifest: URL = try XCTUnwrap(URL(string: "https://adapter.example.com/v1/manifest.json"))
        for value in ["https://adapter.example.com/other.js", "https://ADAPTER.example.com:443/other.js"] {
            XCTAssertTrue(try ThunderEndpoint.isAllowedAdapterURL(XCTUnwrap(URL(string: value)), manifestURL: manifest), value)
        }
        let rejected: [String] = [
            "http://adapter.example.com/a.js",
            "https://adapter.example.com:444/a.js",
            "https://adapter.example.com.evil.example/a.js",
            "https://api.splatnet3.com/a.js",
            "https://user@adapter.example.com/a.js",
            "https://adapter.example.com/a.js#fragment",
        ]
        for value in rejected {
            XCTAssertFalse(try ThunderEndpoint.isAllowedAdapterURL(XCTUnwrap(URL(string: value)), manifestURL: manifest), value)
        }
    }

    func testDefaultManifestAllowsOnlyItsOwnHTTPSOrigin() throws {
        let base = "raw.githubusercontent.com/av5ja/av5ja_thunder_sdk/master/dist/adapter/v1/splatnet3-adapter.js"
        XCTAssertTrue(try ThunderEndpoint.isAllowedAdapterURL(XCTUnwrap(URL(string: "https://\(base)"))))
        let rejected: [String] = [
            "http://\(base)",
            "https://api.splatnet3.com/v3/adapter/v1/splatnet3-adapter.js",
            "https://github.com/av5ja/av5ja_thunder_sdk/raw/master/dist/adapter/v1/splatnet3-adapter.js",
            "https://raw.githubusercontent.com.evil.example/splatnet3-adapter.js",
            "https://raw.githubusercontent.com:444/splatnet3-adapter.js",
        ]
        for value in rejected {
            XCTAssertFalse(try ThunderEndpoint.isAllowedAdapterURL(XCTUnwrap(URL(string: value))), value)
        }
    }

    func testAdapterManifestURLFromInfoPlistRequiresHTTPS() throws {
        for (value, isAccepted) in [("https://plist.example.com/manifest.json", true), ("http://plist.example.com/manifest.json", false)] {
            let bundleURL: URL = FileManager.default.temporaryDirectory
                .appendingPathComponent("ThunderEndpoint-\(UUID().uuidString).bundle", isDirectory: true)
            addTeardownBlock { try? FileManager.default.removeItem(at: bundleURL) }
            let infoPlistURL: URL = bundleURL.appendingPathComponent("Contents/Info.plist", isDirectory: false)
            try FileManager.default.createDirectory(at: infoPlistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let plist: [String: Any] = ["CFBundleIdentifier": "com.example.adapter", ThunderEndpoint.adapterManifestURLInfoKey: value]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: infoPlistURL)

            let resolved: URL = try ThunderEndpoint.resolveAdapterManifestURL(bundle: XCTUnwrap(Bundle(url: bundleURL)))
            XCTAssertEqual(resolved.absoluteString, isAccepted ? value : ThunderEndpoint.defaultAdapterManifestURL.absoluteString)
        }
    }

    func testValidatedHTTPURLRejectsInvalidValues() {
        XCTAssertEqual(ThunderEndpoint.validatedHTTPURL(from: " https://api.splatnet3.com ")?.absoluteString, "https://api.splatnet3.com")
        XCTAssertEqual(ThunderEndpoint.validatedHTTPURL(from: "http://127.0.0.1:8080")?.absoluteString, "http://127.0.0.1:8080")
        XCTAssertNil(ThunderEndpoint.validatedHTTPURL(from: ""))
        XCTAssertNil(ThunderEndpoint.validatedHTTPURL(from: "   "))
        XCTAssertNil(ThunderEndpoint.validatedHTTPURL(from: "$(THUNDER_API_BASE_URL)"))
        XCTAssertNil(ThunderEndpoint.validatedHTTPURL(from: "ftp://example.com"))
        XCTAssertNil(ThunderEndpoint.validatedHTTPURL(from: "https://"))
        XCTAssertNil(ThunderEndpoint.validatedHTTPURL(from: "not a url"))
    }

    func testConcurrentAccessIsThreadSafe() throws {
        defer { ThunderEndpoint.reset() }
        let urls: [URL] = try [
            XCTUnwrap(URL(string: "https://api-1.example.com")),
            XCTUnwrap(URL(string: "https://api-2.example.com")),
        ]
        DispatchQueue.concurrentPerform(iterations: 64) { iteration in
            if iteration.isMultiple(of: 3) {
                ThunderEndpoint.reset()
            } else {
                ThunderEndpoint.configure(apiBaseURL: urls[iteration % urls.count])
            }
            let current: URL = ThunderEndpoint.apiBaseURL
            XCTAssertTrue(current == ThunderEndpoint.defaultAPIBaseURL || urls.contains(current))
        }
    }
}
