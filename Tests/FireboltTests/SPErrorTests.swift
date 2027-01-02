//
//  SPErrorTests.swift
//  FireboltTests
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

@testable import Firebolt
import Foundation
import Mudmouth
import XCTest

internal final class SPErrorTests: XCTestCase {
    func testMatchesDistinguishesEveryCaseAndValue() {
        let errors: [SPError] = [
            .Token(.Invalid),
            .Token(.Expired),
            .Token(.DataCorrupted),
            .FileNotFound,
            .DataNotFound,
            .DecodingFailed(.dataCorrupted(.init(codingPath: [], debugDescription: ""))),
            .DecodingFailed(.valueNotFound(Int.self, .init(codingPath: [], debugDescription: ""))),
            .DecodingFailed(.valueNotFound(String.self, .init(codingPath: [], debugDescription: ""))),
            .EncodingFailed,
            .UnsupportedHash("a"),
            .UnsupportedHash("b"),
            .UnsupportedId(1),
            .UnsupportedId(2),
            .RequestTimeout,
            .StatusCode(nil, 400),
            .StatusCode(nil, 429),
            .StatusCode(nil, 503),
            .ResponseValidationFailed,
            .ResponseSerializationFailed,
            .SessionTaskFailed,
            .Unauthorized,
            .UnknownError,
            .FatalError,
            .InvalidSignature,
        ]
        for (lhsIndex, lhs) in errors.enumerated() {
            for (rhsIndex, rhs) in errors.enumerated() {
                XCTAssertEqual(lhs.matches(rhs), lhsIndex == rhsIndex, "\(lhs) / \(rhs)")
            }
        }
    }

    func testMatchesIgnoresStatusCodeURL() {
        let url: URL = .init(unsafeString: "https://example.com")
        XCTAssertTrue(SPError.StatusCode(url, 429).matches(.StatusCode(nil, 429)))
    }

    func testHTTPStatusCode() {
        XCTAssertEqual(SPError.StatusCode(nil, 429).httpStatusCode, 429)
        XCTAssertNil(SPError.Unauthorized.httpStatusCode)
    }

    func testUnauthorizedHasReadableDescription() {
        let description: String = SPError.Unauthorized.localizedDescription
        XCTAssertFalse(description.isEmpty)
        XCTAssertFalse(description.contains("SPError error 12"), description)
    }
}
