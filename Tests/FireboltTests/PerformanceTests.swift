//
//  PerformanceTests.swift
//  FireboltTests
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

@testable import Firebolt
import Foundation
import XCTest

internal final class PerformanceTests: XCTestCase {
    private static let iterations: Int = 1_000

    func testResultIdParsingPerformance() throws {
        let ids: [String] = (0 ..< Self.iterations).map { index in
            CoopHistoryDetail.Id(
                nplnUserId: "abcdefghij0123456789",
                playTime: .init(timeIntervalSince1970: TimeInterval(1_717_158_896 + index)),
                uuid: UUID()
            ).id
        }
        XCTAssertEqual(try ids.map { try CoopHistoryDetail.Id($0).id }, ids)
        measure {
            for id in ids {
                _ = try? CoopHistoryDetail.Id(id)
            }
        }
    }

    func testJWTDecodingPerformance() throws {
        let tokens: [String] = try (0 ..< Self.iterations).map { try Self.token(sub: $0) }
        XCTAssertEqual(try tokens.map { try JWT<GameWebToken.Token>(rawValue: $0).payload.sub }, Array(0 ..< Self.iterations))
        measure {
            for token in tokens {
                _ = try? JWT<GameWebToken.Token>(rawValue: token)
            }
        }
    }
}
