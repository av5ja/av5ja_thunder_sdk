//
//  ParsingTests.swift
//  FireboltTests
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

@testable import Firebolt
import Foundation
import Mudmouth
import XCTest

internal final class ParsingTests: XCTestCase {
    // MARK: - Base64URL

    func testBase64URLDecodesAllPaddingLengths() {
        for value in ["", "a", "ab", "abc", "abcd", "abcde"] {
            XCTAssertEqual(value.base64EncodedString.base64DecodedString, value)
            XCTAssertEqual(Data(value.utf8).base64EncodedString().base64DecodedString, value, "padded input")
        }
        XCTAssertEqual("YWJj".base64DecodedString, "abc") // count % 4 == 0
        XCTAssertNil("YWJjZ".base64DecodedString) // count % 4 == 1 is never valid
        XCTAssertEqual("YQ".base64DecodedString, "a") // count % 4 == 2
        XCTAssertEqual("YWI".base64DecodedString, "ab") // count % 4 == 3
    }

    func testBase64URLDecodesURLSafeAlphabet() {
        XCTAssertEqual("fn5-".base64DecodedString, "~~~")
        XCTAssertEqual("Pz8_".base64DecodedString, "???")
        XCTAssertEqual("~~~".base64EncodedString, "fn5-")
        XCTAssertEqual("???".base64EncodedString, "Pz8_")
    }

    func testBase64URLRejectsInvalidInput() {
        XCTAssertNil("!!!!".base64DecodedString)
        XCTAssertNil("__79".base64DecodedString, "decodes to bytes that are not UTF-8")
    }

    // MARK: - JWT

    func testJWTDecodesValidToken() throws {
        let rawValue: String = try Self.token(sub: 42, expiresIn: 3_600)
        let token: JWT<GameWebToken.Token> = try .init(rawValue: rawValue)
        XCTAssertEqual(token.payload.sub, 42)
        XCTAssertEqual(token.payload.links.networkServiceAccount.id, "nsa-id")
        XCTAssertEqual(token.rawValue, rawValue)
        XCTAssertTrue(token.payload.isValid)
        XCTAssertFalse(token.isRefreshNeeded)

        let restored = try JSONDecoder().decode([JWT<GameWebToken.Token>].self, from: JSONEncoder().encode([token]))
        XCTAssertEqual(restored.first?.rawValue, rawValue)
    }

    func testExpiredJWTIsNotValid() throws {
        let token: JWT<GameWebToken.Token> = try .init(rawValue: Self.token(expiresIn: -3_600))
        XCTAssertFalse(token.payload.isValid)
        XCTAssertTrue(token.isRefreshNeeded)
    }

    func testJWTRejectsMalformedTokens() throws {
        let valid: [String] = try Self.token().components(separatedBy: ".")
        let malformed: [String] = [
            "",
            "..",
            "a.b.c",
            valid[0],
            "\(valid[0]).\(valid[1])",
            "\(valid[0]).\(valid[1]).",
            "\(valid[0]).\(valid[1].dropLast(8)).\(valid[2])",
            "!!!.\(valid[1]).\(valid[2])",
            "\(valid[0]).__79.\(valid[2])",
            "\(#"{"alg":"none"}"#.base64EncodedString).\(valid[1]).\(valid[2])",
            "\(valid[0]).\("{}".base64EncodedString).\(valid[2])",
            "\(valid.joined(separator: ".")).extra",
        ]
        for rawValue in malformed {
            XCTAssertThrowsError(try JWT<GameWebToken.Token>(rawValue: rawValue), rawValue) { error in
                XCTAssertEqual((error as? SPError)?.matches(.Token(.DataCorrupted)), true)
            }
            XCTAssertThrowsError(try JSONDecoder().decode([JWT<GameWebToken.Token>].self, from: JSONEncoder().encode([rawValue])), rawValue)
        }
    }

    // MARK: - String.capture

    func testCaptureUsesUTF16Range() {
        XCTAssertEqual("🦑🦑🦑🐙id=abc".capture(pattern: "id=([a-z]+)", group: 1), "abc")
        XCTAssertEqual("🦑🦑🦑🐙a1 b2".capture(pattern: "[a-z][0-9]"), ["a1", "b2"])
    }

    func testCaptureIgnoresUnmatchedGroups() {
        XCTAssertNil("b".capture(pattern: "(a)|(b)", group: 1))
        XCTAssertNil("b".capture(pattern: "(a)|(b)", group: 5))
        XCTAssertEqual("b".capture(pattern: "(a)|(b)", group: 2), "b")
    }

    func testRegexCacheReusesCompiledInstances() throws {
        let regex: NSRegularExpression = try XCTUnwrap(RegexCache.regex(for: "cached-[a-z]+"))
        XCTAssertIdentical(RegexCache.regex(for: "cached-[a-z]+"), regex)
        XCTAssertNil(RegexCache.regex(for: "("))
        XCTAssertTrue("a".capture(pattern: "(").isEmpty)
    }

    func testRegexCacheIsThreadSafeBeyondCapacity() {
        let failures: Locked<Int> = .init(0)
        DispatchQueue.concurrentPerform(iterations: RegexCache.capacity * 8, execute: { index in
            let value: Int = index % (RegexCache.capacity * 2)
            if "id=\(value);".capture(pattern: "id=(\(value));", group: 1) != "\(value)" {
                failures.withValue({ $0 += 1 })
            }
        })
        XCTAssertEqual(failures.withValue({ $0 }), 0)
    }

    // MARK: - Dates

    func testResultIdRoundTrip() throws {
        let uuid: UUID = try XCTUnwrap(.init(uuidString: "01234567-89AB-CDEF-0123-456789ABCDEF"))
        let id: CoopHistoryDetail.Id = .init(nplnUserId: "abcdefghij0123456789", playTime: .init(timeIntervalSince1970: 1_717_158_896), uuid: uuid)
        XCTAssertEqual(
            id.id.base64DecodedString,
            "CoopHistoryDetail-u-abcdefghij0123456789:20240531T123456_01234567-89ab-cdef-0123-456789abcdef"
        )
        let decoded: CoopHistoryDetail.Id = try .init(id.id)
        XCTAssertEqual(decoded.nplnUserId, id.nplnUserId)
        XCTAssertEqual(decoded.playTime, id.playTime)
        XCTAssertEqual(decoded.uuid, uuid)
        XCTAssertThrowsError(try CoopHistoryDetail.Id("invalid"))
    }

    func testAtomDateRoundTripKeepsMilliseconds() throws {
        let encoder: JSONEncoder = .init(dateEncodingStrategy: .atom)
        let decoder: JSONDecoder = .init(dateDecodingStrategy: .atom)
        for value in ["1970-01-01T00:00:00.000Z", "2024-05-31T12:34:56.123Z", "2024-05-31T12:34:56.999Z"] {
            let json: Data = .init("[\"\(value)\"]".utf8)
            XCTAssertEqual(try encoder.encode(decoder.decode([Date].self, from: json)), json)
        }
    }

    // MARK: - SecretKeys

    func testSecretKeysDefaultToEmptyString() {
        XCTAssertEqual(SecretKeys.value(forKey: "THUNDER_BULLET_TOKEN", environment: [:]), "")
        XCTAssertEqual(SecretKeys.value(forKey: "THUNDER_BULLET_TOKEN", environment: ["THUNDER_BULLET_TOKEN": "token"]), "token")
    }
}
