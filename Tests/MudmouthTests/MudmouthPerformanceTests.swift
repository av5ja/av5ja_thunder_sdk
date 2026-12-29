//
//  MudmouthPerformanceTests.swift
//  MudmouthTests
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import Foundation
import Gzip
import NIO
import NIOHTTP1
import XCTest

@testable import MudmouthCore

internal final class MudmouthPerformanceTests: XCTestCase {
    /// 展開後のサイズがちょうど`count`になるレスポンス
    private func makeGzippedBody(count: Int) throws -> ByteBuffer {
        let prefix: String = #"{"bulletToken":"token","padding":""#
        let suffix: String = #""}"#
        // 圧縮率が極端に高くならないように、再現性のある疑似乱数で埋める
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        let padding: [UInt8] = (0..<(count - prefix.utf8.count - suffix.utf8.count)).map({ _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return UInt8(ascii: "a") + UInt8((state >> 33) % 26)
        })
        let data: Data = Data(prefix.utf8) + Data(padding) + Data(suffix.utf8)
        XCTAssertEqual(data.count, count)
        return .init(bytes: try data.gzipped())
    }

    /// ネットワークから届くときと同じように分割して渡す
    private func parse(_ body: ByteBuffer) -> HTTP.Request {
        let request: HTTP.Request = .init(head: .init(version: .http1_1, method: .POST, uri: "/"))
        var body: ByteBuffer = body
        while let part: ByteBuffer = body.readSlice(length: min(body.readableBytes, 16 * 1_024)), part.readableBytes > 0 {
            request.add(part)
        }
        return request
    }

    func testGzippedBodyIsCappedAfterInflation() throws {
        let accepted: HTTP.Request = parse(try makeGzippedBody(count: HTTP.maxBodyBytes))
        XCTAssertEqual(accepted.body.bulletToken, "token")
        // 圧縮後は上限に収まっていても、展開後に超えるものは読み取らない
        let rejected: HTTP.Request = parse(try makeGzippedBody(count: HTTP.maxBodyBytes + 1))
        XCTAssertFalse(rejected.isOverflowed)
        XCTAssertTrue(rejected.body.isEmpty)
    }

    func testGzippedBodyParsingPerformance() throws {
        let body: ByteBuffer = try makeGzippedBody(count: HTTP.maxBodyBytes)
        measure(metrics: [XCTClockMetric(), XCTMemoryMetric()], block: {
            XCTAssertEqual(parse(body).body.bulletToken, "token")
        })
    }

    func testConnectAuthorityParsingPerformance() {
        let authorities: [String] = [
            "api.lp1.av5ja.srv.nintendo.net:443", "[2001:db8::1]:443", "example.com:99999", "::1:443",
        ]
        let iterations: Int = 10_000
        measure(metrics: [XCTClockMetric()], block: {
            var count: Int = 0
            for _ in 0..<iterations {
                count += authorities.compactMap({ ConnectAuthority($0) }).count
            }
            XCTAssertEqual(count, iterations * 2)
        })
    }
}
