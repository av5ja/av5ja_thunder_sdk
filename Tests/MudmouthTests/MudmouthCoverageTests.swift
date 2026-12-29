//
//  MudmouthCoverageTests.swift
//  MudmouthTests
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import CryptoKit
import Foundation
import Gzip
import NIO
import NIOHTTP1
import XCTest

@testable import MudmouthCore

private let tokenHost: String = "api.lp1.av5ja.srv.nintendo.net"

private enum MissingKey: String, CodingKey {
    case value
}

internal final class MudmouthCoverageTests: XCTestCase {
    private func makeRequest(maxBodyBytes: Int = HTTP.maxBodyBytes) -> HTTP.Request {
        .init(head: .init(version: .http1_1, method: .POST, uri: "/api/bullet_tokens"), maxBodyBytes: maxBodyBytes)
    }

    /// `CONNECT`を送り、応答のステータスと上流に接続しようとした宛先を返す
    private func connect(
        to uri: String,
        allowedHosts: Set<String> = [tokenHost]
    ) throws -> (status: HTTPResponseStatus, targets: [ConnectAuthority]) {
        var targets: [ConnectAuthority] = []
        let channel: EmbeddedChannel = .init(handler: ConnectHandler(allowedHosts: allowedHosts, connector: { eventLoop, authority in
            targets.append(authority)
            return eventLoop.makeFailedFuture(ChannelError.eof)
        }))
        try channel.connect(to: .init(ipAddress: "127.0.0.1", port: 1)).wait()
        try channel.writeInbound(HTTPServerRequestPart.head(.init(version: .http1_1, method: .CONNECT, uri: uri)))
        try channel.writeInbound(HTTPServerRequestPart.end(nil))
        let part: HTTPServerResponsePart = try XCTUnwrap(try channel.readOutbound(as: HTTPServerResponsePart.self))
        guard case .head(let head) = part
        else {
            throw ChannelError.inappropriateOperationForState
        }
        channel.embeddedEventLoop.run()
        XCTAssertFalse(channel.isActive, uri)
        return (head.status, targets)
    }

    private func parse(_ headers: [(String, String)]) -> SP3Headers {
        HTTPRequestHead(version: .http1_1, method: .POST, uri: "/", headers: .init(headers)).dictionaryObject
    }
}

// MARK: - Configuration

internal extension MudmouthCoverageTests {
    func testDefaultConfigurationIsSelfSignedAuthority() {
        let configuration: Configuration = .default
        XCTAssertTrue(configuration.isValid)
        XCTAssertEqual(configuration.subject, "Mudmouth")
        XCTAssertEqual(configuration.issuer, "@Salmonia3JP")
        XCTAssertEqual(configuration.certificate.issuer, configuration.certificate.subject)
        XCTAssertEqual(
            configuration.notValidAfter.timeIntervalSince(configuration.notValidBefore),
            60 * 60 * 24 * 365 * 5,
            accuracy: 1
        )
    }

    func testMismatchedPrivateKeyIsInvalid() {
        let configuration: Configuration = .init(
            certificate: Configuration.default.certificate,
            privateKey: P256.Signing.PrivateKey()
        )
        XCTAssertFalse(configuration.isValid)
    }

    func testConfigurationCodableRoundTrip() throws {
        let original: Configuration = .default
        let data: Data = try JSONEncoder().encode(original)
        let keys: [String: String] = try JSONDecoder().decode([String: String].self, from: data)
        XCTAssertEqual(Set(keys.keys), ["certificate", "privateKey"])

        let decoded: Configuration = try JSONDecoder().decode(Configuration.self, from: data)
        XCTAssertEqual(decoded.certificate, original.certificate)
        XCTAssertEqual(decoded.privateKey.publicKey, original.privateKey.publicKey)
        XCTAssertEqual(decoded.fingerprint, original.fingerprint)
        XCTAssertTrue(decoded.isValid)
        XCTAssertNoThrow(try decoded.makeServerContext())
    }

    func testDecodingInvalidConfigurationThrows() {
        let invalid: [String] = [
            "{}",
            #"{"certificate":"AAAA"}"#,
            #"{"certificate":"AAAA","privateKey":"AAAA"}"#,
            #"{"certificate":1,"privateKey":2}"#,
        ]
        for json: String in invalid {
            XCTAssertThrowsError(try JSONDecoder().decode(Configuration.self, from: Data(json.utf8)), json)
        }
    }

    func testFingerprintIsDeterministicSHA256() {
        let configuration: Configuration = .default
        let fingerprint: String = configuration.fingerprint
        let octets: [Substring] = fingerprint.split(separator: ":", omittingEmptySubsequences: false)
        XCTAssertEqual(octets.count, SHA256.byteCount)
        XCTAssertTrue(octets.allSatisfy({ $0.count == 2 && $0.allSatisfy({ "0123456789ABCDEF".contains($0) }) }), fingerprint)
        let digest: [UInt8] = .init(SHA256.hash(data: configuration.certificate.derRepresentation))
        XCTAssertEqual(octets.compactMap({ UInt8($0, radix: 16) }), digest)
        XCTAssertEqual(configuration.fingerprint, fingerprint)
        XCTAssertNotEqual(Configuration.default.fingerprint, fingerprint)
    }

    func testCertificatePEMIsDelimited() {
        let pem: String = Configuration.default.certificate.pemRepresentation
        XCTAssertTrue(pem.hasPrefix("-----BEGIN CERTIFICATE-----"))
        XCTAssertTrue(pem.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("-----END CERTIFICATE-----"))
    }

    func testServerContextSupportsAuthorityAndLeaf() {
        let authority: Configuration = .default
        let leaf: Configuration = authority.generate()
        XCTAssertNoThrow(try authority.makeServerContext())
        XCTAssertNoThrow(try leaf.makeServerContext())
        XCTAssertTrue(leaf.isValid)
        XCTAssertEqual(leaf.subject, "Salmonia3 Signed")
        XCTAssertEqual(leaf.certificate.issuer, authority.certificate.subject)
        XCTAssertNotEqual(leaf.fingerprint, authority.fingerprint)
    }
}

// MARK: - ConnectAuthority

internal extension MudmouthCoverageTests {
    func testIPv6AuthorityLiterals() {
        XCTAssertEqual(ConnectAuthority("[::1]:443"), .init(host: "::1", port: 443))
        XCTAssertEqual(ConnectAuthority("[2001:db8::1]:443"), .init(host: "2001:db8::1", port: 443))
        XCTAssertEqual(ConnectAuthority("[2001:DB8::1]:443"), .init(host: "2001:db8::1", port: 443))
        XCTAssertNil(ConnectAuthority("2001:db8::1:443"))
        XCTAssertNil(ConnectAuthority("[2001:db8::1]"))
        XCTAssertNil(ConnectAuthority("[2001:db8::1]:"))
    }

    func testPortBoundaries() {
        for host: String in [tokenHost, "[::1]"] {
            for port: String in ["0", "65536", "-1", "abc", "", " 443", "443 ", "４４３"] {
                XCTAssertNil(ConnectAuthority("\(host):\(port)"), "\(host):\(port)")
            }
        }
        XCTAssertEqual(ConnectAuthority("\(tokenHost):1")?.port, 1)
        XCTAssertEqual(ConnectAuthority("\(tokenHost):65535")?.port, 65_535)
        XCTAssertNil(ConnectAuthority(":443"))
        XCTAssertNil(ConnectAuthority("[]:443"))
    }

    func testConnectMatchesHostCaseInsensitively() throws {
        let result = try connect(to: "\(tokenHost.uppercased()):443")
        // 許可された宛先は上流への接続を試みる(ここでは失敗させている)
        XCTAssertEqual(result.status, .badGateway)
        XCTAssertEqual(result.targets, [.init(host: tokenHost, port: 443)])
    }

    func testConnectAllowsOnlyPort443() throws {
        for port: Int in [1, 80, 444, 8_443, 65_535] {
            let result = try connect(to: "\(tokenHost):\(port)")
            XCTAssertEqual(result.status, .forbidden, "\(port)")
            XCTAssertTrue(result.targets.isEmpty, "\(port)")
        }
        XCTAssertEqual(ConnectHandler.allowedPort, 443)
        XCTAssertEqual(try connect(to: "\(tokenHost):443").targets.count, 1)
    }

    func testConnectHandlesIPv6Targets() throws {
        let allowed = try connect(to: "[2001:db8::1]:443", allowedHosts: ["2001:db8::1"])
        XCTAssertEqual(allowed.targets, [.init(host: "2001:db8::1", port: 443)])
        let rejected = try connect(to: "[2001:db8::1]:443")
        XCTAssertEqual(rejected.status, .forbidden)
        XCTAssertTrue(rejected.targets.isEmpty)
    }
}

// MARK: - HTTP Body

internal extension MudmouthCoverageTests {
    func testBodyAssemblesManyChunks() throws {
        let json: Data = .init(#"{"bulletToken":"token","lang":"ja-JP","is_noe_country":"false"}"#.utf8)
        let payloads: [Data] = [json, try json.gzipped()]
        for data: Data in payloads {
            for size: Int in [1, 3, 7] {
                let request: HTTP.Request = makeRequest()
                for offset: Int in stride(from: 0, to: data.count, by: size) {
                    request.add(.init(bytes: data.dropFirst(offset).prefix(size)))
                }
                XCTAssertEqual(request.bodyBytes, data.count)
                XCTAssertEqual(request.body.bulletToken, "token")
                XCTAssertEqual(request.body.lang, "ja-JP")
                XCTAssertEqual(request.body.isNoeCountry, "false")
            }
        }
    }

    func testCorruptGzipBodyYieldsNothing() throws {
        let valid: [UInt8] = .init(try Data(#"{"bulletToken":"token"}"#.utf8).gzipped())
        // 末尾8バイトはCRC32と展開後のサイズ
        var badChecksum: [UInt8] = valid
        badChecksum[badChecksum.count - 8] ^= 0xFF
        let corrupted: [[UInt8]] = [
            [0x1F, 0x8B],
            [0x1F, 0x8B, 0xFF, 0xFF, 0xFF, 0xFF],
            badChecksum,
            .init(valid.dropLast()),
        ]
        for bytes: [UInt8] in corrupted {
            XCTAssertNil(ByteBuffer(bytes: bytes).inflated(maxBytes: HTTP.maxBodyBytes), "\(bytes)")
            let request: HTTP.Request = makeRequest()
            request.add(.init(bytes: bytes))
            XCTAssertTrue(request.body.isEmpty, "\(bytes)")
            XCTAssertFalse(request.isOverflowed)
        }
    }

    func testUnsupportedJSONShapesYieldNothing() {
        for json: String in ["", "not json", "[]", #""token""#, #"{"bulletToken":1,"lang":null}"#] {
            let request: HTTP.Request = makeRequest()
            request.add(.init(string: json))
            XCTAssertTrue(request.body.isEmpty, json)
        }
    }

    func testRepeatedBodyAccessIsConsistent() throws {
        let request: HTTP.Request = makeRequest()
        XCTAssertTrue(request.body.isEmpty)
        request.add(.init(bytes: try Data(#"{"bulletToken":"token","lang":"ja-JP","unknown":"x"}"#.utf8).gzipped()))
        let first: SP3Headers = request.body
        let second: SP3Headers = request.body
        XCTAssertEqual(first.map(\.key), second.map(\.key))
        XCTAssertEqual(first.map(\.value), second.map(\.value))
        XCTAssertEqual(first.count, 2)
    }

    func testOverflowInvalidatesDecodedBody() {
        let request: HTTP.Request = makeRequest(maxBodyBytes: 32)
        request.add(.init(string: #"{"lang":"ja-JP"}"#))
        XCTAssertEqual(request.body.lang, "ja-JP")
        request.add(.init(repeating: 0x20, count: 32))
        XCTAssertTrue(request.isOverflowed)
        XCTAssertTrue(request.body.isEmpty)
    }
}

// MARK: - SP3Header

internal extension MudmouthCoverageTests {
    func testMissingHeadersResolveToNil() {
        let headers: SP3Headers = parse([("Content-Type", "application/json")])
        XCTAssertEqual(headers.count, 1)
        XCTAssertNil(headers.bulletToken)
        XCTAssertNil(headers.gameWebToken)
        XCTAssertNil(headers.version)
        XCTAssertNil(headers.agent)
        XCTAssertNil(headers.origin)
        XCTAssertNil(headers.lang)
        XCTAssertNil(headers.isNoeCountry)
        XCTAssertNil(headers.referer)
    }

    /// ヘッダー名の大文字と小文字を区別せずに照合する
    func testHeaderNamesAreMatchedCaseInsensitively() {
        let mixed: SP3Headers = parse([
            ("cookie", "_gtoken=abc"),
            ("user-agent", "agent"),
            ("X-Web-View-Ver", "6.0.0"),
            ("referer", "https://example.com"),
        ])
        XCTAssertEqual(mixed.count, 4)
        XCTAssertEqual(mixed.gameWebToken, "abc")
        XCTAssertEqual(mixed.agent, "agent")
        XCTAssertEqual(mixed.version, "6.0.0")
        XCTAssertEqual(mixed.referer, "https://example.com")
        XCTAssertEqual(parse([("COOKIE", "_gtoken=xyz")]).gameWebToken, "xyz")
        XCTAssertEqual(SP3Header(key: "authorization", value: "Bearer token")?.key, .authorization)
        XCTAssertEqual(SP3Header(key: "Authorization", value: "Bearer token")?.key, .authorization)
        XCTAssertEqual(SP3Header(key: "AUTHORIZATION", value: "Bearer token")?.key, .authorization)
    }

    func testGameWebTokenIsExtractedFromCookies() {
        let expected: String = "eyJ0.eyJz-_1.sig_-2"
        let cookies: [String] = [
            "_gtoken=\(expected)",
            "_gtoken=\(expected); _dnt=1",
            "_dnt=1; _gtoken=\(expected)",
            "a=1; _ga=GA1.2.3; _gtoken=\(expected); b=2; c=",
        ]
        for cookie: String in cookies {
            XCTAssertEqual(parse([("Cookie", cookie)]).gameWebToken, expected, cookie)
        }
        XCTAssertNil(parse([("Cookie", "_dnt=1; gtoken=abc; _ga=GA1")]).gameWebToken)
        XCTAssertNil(parse([("Cookie", "")]).gameWebToken)
    }

    func testEmptyGameWebTokenReturnsNil() {
        for cookie: String in ["_gtoken=", "_gtoken=; _dnt=1", "_dnt=1; _gtoken=", "_dnt=1; _gtoken=; other=1"] {
            XCTAssertNil(parse([("Cookie", cookie)]).gameWebToken, cookie)
        }
    }

    func testGameWebTokenIsExtractedAfterNonASCIICookies() {
        let expected: String = "eyJ0.eyJz-_1.sig_-2"
        let cookies: [String] = ["name=イカ🦑🎮👨‍👩‍👧‍👦; _gtoken=\(expected)", "note=テスト🍣🎯; lang=日本語; _gtoken=\(expected); tail=末尾"]
        for cookie: String in cookies {
            XCTAssertEqual(parse([("Cookie", cookie)]).gameWebToken, expected, cookie)
        }
        XCTAssertNil("abc".capture(pattern: "([a-z]+)", group: 2))
        XCTAssertNil("b".capture(pattern: "(a)?(b)", group: 1))
        XCTAssertNil("abc".capture(pattern: "[", group: 0))
    }

    func testBase64EncodedHeadersRoundTrip() throws {
        let headers: SP3Headers = parse([("User-Agent", "agent"), ("Cookie", "_gtoken=abc")])
        let data: Data = try XCTUnwrap(Data(base64Encoded: headers.base64EncodedString))
        let decoded: SP3Headers = try JSONDecoder().decode(SP3Headers.self, from: data)
        XCTAssertEqual(decoded.map(\.key), headers.map(\.key))
        XCTAssertEqual(decoded.gameWebToken, "abc")
        XCTAssertEqual(decoded.agent, "agent")
    }
}

// MARK: - Errors

internal extension MudmouthCoverageTests {
    func testMMErrorDescriptionsAreDistinct() {
        let errors: [MMError] = [.NotGranted, .NotFound, .ServerUnavailable]
        let descriptions: [String] = errors.compactMap(\.errorDescription)
        XCTAssertEqual(descriptions.count, errors.count)
        XCTAssertEqual(Set(descriptions).count, errors.count)
        XCTAssertFalse(descriptions.contains(where: \.isEmpty))
        XCTAssertEqual(errors.map(\.localizedDescription), descriptions)
    }

    func testSPErrorTitlesAreDistinct() {
        let context: DecodingError.Context = .init(codingPath: [], debugDescription: "broken")
        let errors: [SPError] = [
            .Token(.Expired),
            .FileNotFound,
            .DataNotFound,
            .DecodingFailed(.dataCorrupted(context)),
            .EncodingFailed,
            .UnsupportedHash("hash"),
            .UnsupportedId(1),
            .RequestTimeout,
            .StatusCode(nil, 404),
            .ResponseValidationFailed,
            .ResponseSerializationFailed,
            .SessionTaskFailed,
            .Unauthorized,
            .UnknownError,
            .FatalError,
            .InvalidSignature,
        ]
        XCTAssertFalse(errors.map(\.title).contains(where: \.isEmpty))
        XCTAssertEqual(Set(errors.map(\.title)).count, errors.count)
        XCTAssertFalse(errors.map(\.localizedDescription).contains(where: \.isEmpty))
    }

    func testSPErrorStatusCodeTitles() {
        let titles: [Int: String] = [
            400: "Bad Request",
            403: "Forbidden",
            404: "Not Found",
            500: "Unavailable",
            530: "Tunnel Error",
            418: "Unsupported Status",
        ]
        for (statusCode, title): (Int, String) in titles {
            XCTAssertEqual(SPError.StatusCode(nil, statusCode).title, title, "\(statusCode)")
        }
    }

    func testDecodingErrorsExposeContextDescription() {
        let context: DecodingError.Context = .init(codingPath: [], debugDescription: "broken")
        let errors: [DecodingError] = [
            .typeMismatch(Int.self, context),
            .valueNotFound(Int.self, context),
            .keyNotFound(MissingKey.value, context),
            .dataCorrupted(context),
        ]
        for error: DecodingError in errors {
            XCTAssertEqual(SPError.DecodingFailed(error).errorDescription, "broken")
        }
    }
}
