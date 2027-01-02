//
//  SPErrorTests.swift
//  FireboltTests
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import Alamofire
@testable import Firebolt
import Foundation
import Mudmouth
import XCTest

internal final class SPErrorTests: XCTestCase {
    /// 全てのケース
    private static let errors: [SPError] = [
        .Token(.Invalid),
        .Token(.Expired),
        .Token(.DataCorrupted),
        .FileNotFound,
        .DataNotFound,
        .DecodingFailed(.dataCorrupted(.init(codingPath: [], debugDescription: "broken"))),
        .DecodingFailed(.valueNotFound(Int.self, .init(codingPath: [], debugDescription: "broken"))),
        .DecodingFailed(.valueNotFound(String.self, .init(codingPath: [], debugDescription: "broken"))),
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

    private static let splatNetURL: URL = .init(unsafeString: "https://api.lp1.av5ja.srv.nintendo.net/api/graphql")
    private static let salmonStatsURL: URL = .init(unsafeString: "https://api.splatnet3.com/v3/schedules")

    func testMatchesDistinguishesEveryCaseAndValue() {
        for (lhsIndex, lhs) in Self.errors.enumerated() {
            for (rhsIndex, rhs) in Self.errors.enumerated() {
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

    func testEveryCaseHasReadableDescription() throws {
        for error in Self.errors {
            let description: String = try XCTUnwrap(error.errorDescription, "\(error)")
            XCTAssertFalse(description.isEmpty, "\(error)")
            XCTAssertEqual(error.localizedDescription, description)
        }
    }

    func testDescriptionIncludesAssociatedValue() {
        XCTAssertEqual(SPError.StatusCode(nil, 400).errorDescription, "Bad Request (HTTP 400)")
        XCTAssertEqual(SPError.StatusCode(nil, 403).errorDescription, "Forbidden (HTTP 403)")
        XCTAssertEqual(SPError.StatusCode(nil, 429).errorDescription, "Unsupported Status (HTTP 429)")
        XCTAssertEqual(SPError.UnsupportedHash("abc").errorDescription, "Unsupported Hash (abc)")
        XCTAssertEqual(SPError.UnsupportedId(42).errorDescription, "Unsupported Id (42)")
    }

    func testDecodingFailedExposesOnlyAdapterCodes() {
        let maximum = "adapter_" + String(repeating: "a", count: 56)
        for code in ["adapter_invalid_output", "adapter_v2", maximum] {
            XCTAssertEqual(Self.decodingFailed(code).errorDescription, code)
        }
        let rejected: [String] = [
            "",
            "broken",
            "Unexpected value {\"bulletToken\":\"secret\"}",
            "invalid_output",
            "adapter_Invalid",
            "adapter_invalid output",
            "adapter_invalid_output\nsecret",
            "adapter_token=secret",
            "adapter_\u{00E9}",
            maximum + "a",
        ]
        for description in rejected {
            XCTAssertEqual(Self.decodingFailed(description).errorDescription, "Decoding Failed", description)
            XCTAssertEqual(Self.decodingFailed(description).localizedDescription, "Decoding Failed", description)
        }
    }

    func testUnsupportedHashExposesOnlyWellFormedHash() {
        let maximum: String = .init(repeating: "f", count: 64)
        for hash in ["aZ09_-", maximum] {
            XCTAssertEqual(SPError.UnsupportedHash(hash).errorDescription, "Unsupported Hash (\(hash))")
        }
        for hash in ["", "a b", "a\nb", "token=secret", "https://example.com/?a", "\u{00E9}", "\u{FF11}", maximum + "f"] {
            XCTAssertEqual(SPError.UnsupportedHash(hash).errorDescription, "Unsupported Hash", hash)
        }
    }

    // MARK: - Authentication status

    func testMapTreatsForbiddenAsUnauthorizedOnlyForSplatNet() throws {
        let error: AFError = .responseValidationFailed(reason: .unacceptableStatusCode(code: 403))
        let splatNet: any Error = try SPError.map(error, response: Self.response(Self.splatNetURL, 403))
        XCTAssertTrue((splatNet as? SPError)?.matches(.Unauthorized) ?? false, "\(splatNet)")

        let salmonStats: any Error = try SPError.map(error, response: Self.response(Self.salmonStatsURL, 403))
        XCTAssertTrue((salmonStats as? SPError)?.matches(.StatusCode(nil, 403)) ?? false, "\(salmonStats)")
    }

    func testAuthenticatorDetectsAuthenticationFailure() throws {
        let authenticator: CredentialAuthenticator = .init(store: MemoryStore(nil))
        let authenticationStatuses: [URL: Set<Int>] = [
            Self.splatNetURL: [401, 403],
            Self.salmonStatsURL: [401],
        ]
        for (url, expected) in authenticationStatuses {
            for status in [401, 403, 500] {
                let result: Bool = try authenticator.didRequest(
                    URLRequest(url: url),
                    with: Self.response(url, status),
                    failDueToAuthenticationError: AFError.responseValidationFailed(reason: .unacceptableStatusCode(code: status))
                )
                XCTAssertEqual(result, expected.contains(status), "\(url) \(status)")
            }
        }
    }

    // MARK: - Logging

    func testFailureMessageExcludesSecrets() throws {
        let url: URL = .init(unsafeString: "https://user:secret@api.splatnet3.com/v3/schedules?token=secret#secret")
        var request: URLRequest = .init(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer secret", forHTTPHeaderField: "Authorization")
        XCTAssertEqual(
            try Firebolt.failureMessage(for: SPError.StatusCode(url, 403), request: request, response: Self.response(url, 403)),
            "GET api.splatnet3.com/v3/schedules Forbidden (HTTP 403)"
        )
        XCTAssertEqual(
            Firebolt.failureMessage(for: SPError.RequestTimeout, request: request, response: nil),
            "GET api.splatnet3.com/v3/schedules Request Timeout"
        )
    }

    func testFailureMessageExcludesUnderlyingErrorDescription() throws {
        let secrets = "Bearer secret-token; Cookie: _gtoken=secret-cookie; https://user:secret-password@example.com/?token=secret-query"
        let userInfo: [String: Any] = try [
            NSLocalizedDescriptionKey: secrets,
            NSLocalizedFailureReasonErrorKey: secrets,
            NSURLErrorFailingURLErrorKey: XCTUnwrap(URL(string: "https://example.com/?token=secret-query")),
        ]
        let errors: [any Error] = [
            NSError(domain: "secret-domain", code: 1, userInfo: userInfo),
            URLError(.cannotConnectToHost, userInfo: userInfo),
        ]
        // `URLError`は`any Error`に変換すると`NSError`として扱われることがある
        let expected: [String] = ["NSError", "URLError"].map { "GET api.splatnet3.com/v3/schedules HTTP 200 \($0)" }
        let request: URLRequest = .init(url: Self.salmonStatsURL)
        for error in errors {
            // テスト対象のエラーの説明に認証情報が含まれていることを確認する
            XCTAssertTrue(error.localizedDescription.contains("secret-token"))
            let message: String = try Firebolt.failureMessage(for: error, request: request, response: Self.response(Self.salmonStatsURL, 200))
            XCTAssertTrue(expected.contains(message), message)
            XCTAssertFalse(message.contains("secret"), message)
        }
    }

    func testFailureMessageExcludesDecodingPayload() throws {
        let request: URLRequest = .init(url: Self.salmonStatsURL)
        XCTAssertEqual(
            try Firebolt.failureMessage(for: Self.decodingFailed("token=secret"), request: request, response: Self.response(Self.salmonStatsURL, 200)),
            "GET api.splatnet3.com/v3/schedules HTTP 200 Decoding Failed"
        )
    }

    private static func decodingFailed(_ debugDescription: String) -> SPError {
        .DecodingFailed(.dataCorrupted(.init(codingPath: [], debugDescription: debugDescription)))
    }

    private static func response(_ url: URL, _ status: Int) throws -> HTTPURLResponse {
        try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil))
    }
}
