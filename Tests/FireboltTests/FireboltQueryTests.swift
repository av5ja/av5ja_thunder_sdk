//
//  FireboltQueryTests.swift
//  FireboltTests
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

@testable import Firebolt
import Foundation
import Mudmouth
import XCTest

internal final class FireboltQueryTests: XCTestCase {
    private static let nplnUserId: String = "abcdefghij0123456789"
    private static let uuidString: String = "01234567-89ab-cdef-0123-456789abcdef"

    // MARK: - GraphQL requests

    func testCoopHistoryQueryRequest() throws {
        try assertGraphQL(
            CoopHistoryQuery(),
            hash: "0f8c33970a425683bb1bdecca50a0ca4fb3c3641c0b2a1237aedfde9c0cb2b8f"
        )
    }

    func testCoopHistoryDetailQueryRequest() throws {
        let uuid: UUID = try XCTUnwrap(.init(uuidString: Self.uuidString))
        let resultId: CoopHistoryDetail.Id = .init(nplnUserId: Self.nplnUserId, playTime: .init(timeIntervalSince1970: 1_717_158_896), uuid: uuid)
        let encoded: String = "Q29vcEhpc3RvcnlEZXRhaWwtdS1hYmNkZWZnaGlqMDEyMzQ1Njc4OToyMDI0MDUzMVQxMjM0NTZfMDEyMzQ1NjctODlhYi1jZGVmLTAxMjMtNDU2Nzg5YWJjZGVm"
        try assertGraphQL(
            CoopHistoryDetailQuery(resultId: resultId),
            hash: "f2d55873a9281213ae27edc171e2b19131b3021a2ae263757543cdd3bf015cc8",
            variables: #"{"coopHistoryDetailId":"\#(encoded)"}"#
        )
    }

    func testCoopRecordQueryRequest() throws {
        try assertGraphQL(
            CoopRecordQuery(),
            hash: "56f989a59643642e0799c90d3f6d0457f5f5f72d4444dfae87043c4a23d13043"
        )
    }

    func testWeaponRecordQueryRequest() throws {
        try assertGraphQL(
            WeaponRecordQuery(),
            hash: "974fad8a1275b415c3386aa212b07eddc3f6582686e4fef286ec4043cdf17135"
        )
    }

    func testHistoryRecordQueryRequest() throws {
        try assertGraphQL(
            HistoryRecordQuery(),
            hash: "0a62c0152f27c4218cf6c87523377521c2cff76a4ef0373f2da3300079bf0388"
        )
    }

    // MARK: - Salmon Stats requests

    func testDispatchRequests() throws {
        try assertDispatch(CoopHistoryQuery(), path: "/v1/histories")
        try assertDispatch(CoopRecordQuery(), path: "/v1/records")
        try assertDispatch(WeaponRecordQuery(), path: "/v1/weapon_records")
    }

    func testCoopScheduleQueryRequest() throws {
        let request: URLRequest = try CoopScheduleQuery().asURLRequest()
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.absoluteString, "https://av5ja-dev.lemonandchan.workers.dev/v3/schedules")
        XCTAssertEqual(request.url?.host, "av5ja-dev.lemonandchan.workers.dev")
        XCTAssertEqual(request.url?.path, "/v3/schedules")
        XCTAssertEqual(request.timeoutInterval, 10)
        XCTAssertTrue((request.allHTTPHeaderFields ?? [:]).isEmpty)
        XCTAssertNil(request.httpBody)
    }

    func testCoopResultQueryRequest() throws {
        let results: [Data] = [Data(#"{"index":0}"#.utf8), Data(#"{"index":1}"#.utf8)]
        let request: URLRequest = try CoopResultQuery(histories: [.init(schedule: Self.schedule(id: "s"), results: results)]).asURLRequest()
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://av5ja-dev.lemonandchan.workers.dev/v3/results")
        XCTAssertEqual(request.url?.host, "av5ja-dev.lemonandchan.workers.dev")
        XCTAssertEqual(request.url?.path, "/v3/results")
        XCTAssertEqual(request.timeoutInterval, 10)
        XCTAssertEqual(request.allHTTPHeaderFields, ["Content-Type": "application/json"])
        let schedule: String = [
            #""bossId":null"#,
            #""endTime":null"#,
            #""id":"s""#,
            #""mode":"REGULAR""#,
            #""rareWeapons":[]"#,
            #""rule":"REGULAR""#,
            #""stageId":1"#,
            #""startTime":null"#,
            #""weaponList":[]"#,
        ].joined(separator: ",")
        XCTAssertEqual(try Self.canonicalBody(request), #"{"histories":[{"results":[{"index":0},{"index":1}],"schedule":{\#(schedule)}}]}"#)
    }

    func testCoopResultQueryEncodesScheduleDatesAsISO8601() throws {
        let schedule: CoopScheduleQuery.Schedule = .init(
            id: "s",
            startTime: .init(timeIntervalSince1970: 0),
            endTime: .init(timeIntervalSince1970: 86_400),
            mode: .LIMITED,
            rule: .BIG_RUN,
            stageId: .init(rawValue: 1),
            bossId: .init(rawValue: 23),
            weaponList: [.init(rawValue: 0)],
            rareWeapons: []
        )
        let request: URLRequest = try CoopResultQuery(histories: [.init(schedule: schedule, results: [])]).asURLRequest()
        let expected: String = [
            #""bossId":23"#,
            #""endTime":"1970-01-02T00:00:00Z""#,
            #""id":"s""#,
            #""mode":"LIMITED""#,
            #""rareWeapons":[]"#,
            #""rule":"BIG_RUN""#,
            #""stageId":1"#,
            #""startTime":"1970-01-01T00:00:00Z""#,
            #""weaponList":[0]"#,
        ].joined(separator: ",")
        XCTAssertEqual(try Self.canonicalBody(request), #"{"histories":[{"results":[],"schedule":{\#(expected)}}]}"#)
    }

    // MARK: - SHA256Hash

    func testHashesAreLowercaseHexOfSHA256Length() {
        let hexDigits: Set<Character> = .init("0123456789abcdef")
        XCTAssertFalse(SHA256Hash.allCases.isEmpty)
        for hash in SHA256Hash.allCases {
            XCTAssertEqual(hash.rawValue.count, 64, "\(hash)")
            XCTAssertTrue(hash.rawValue.allSatisfy({ hexDigits.contains($0) }), "\(hash)")
            XCTAssertEqual(hash.id, hash.rawValue, "\(hash)")
        }
    }

    func testHashesAreUnique() {
        XCTAssertEqual(Set(SHA256Hash.allCases.map(\.rawValue)).count, SHA256Hash.allCases.count)
    }

    // MARK: - UserInfo

    func testUserInfoCodableRoundTrip() throws {
        let gameWebToken: String = try Self.token(sub: 7)
        let userInfo: UserInfo = try .init(bulletToken: "bullet", gameWebToken: gameWebToken, version: "6.0.0", userAgent: "agent")
        let decoded: UserInfo = try JSONDecoder().decode(UserInfo.self, from: JSONEncoder().encode(userInfo))
        XCTAssertEqual(decoded.bulletToken.token, "bullet")
        XCTAssertEqual(decoded.bulletToken.expiresIn, userInfo.bulletToken.expiresIn)
        XCTAssertEqual(decoded.gameWebToken.rawValue, gameWebToken)
        XCTAssertEqual(decoded.gameWebToken.payload.sub, 7)
        XCTAssertEqual(decoded.version, "6.0.0")
        XCTAssertEqual(decoded.userAgent, "agent")
        XCTAssertEqual(decoded.id, "nsa-id")
    }

    func testNewCredentialIsValidForTwoHours() throws {
        let before: Date = .init()
        let userInfo: UserInfo = try Self.credential("bullet")
        let after: Date = .init()
        XCTAssertFalse(userInfo.requiresRefresh)
        XCTAssertFalse(userInfo.bulletToken.requiresRefresh)
        XCTAssertGreaterThanOrEqual(userInfo.bulletToken.expiresIn, before.addingTimeInterval(7_200))
        XCTAssertLessThanOrEqual(userInfo.bulletToken.expiresIn, after.addingTimeInterval(7_200))
    }

    func testRequiresRefreshFollowsBulletTokenExpiry() throws {
        let now: TimeInterval = Date().timeIntervalSinceReferenceDate
        for (expiresIn, requiresRefresh) in [(now - 60, true), (now + 60, false)] {
            let json: Data = .init(#"{"token":"t","expiresIn":\#(expiresIn)}"#.utf8)
            let token: UserInfo.Token = try JSONDecoder().decode(UserInfo.Token.self, from: json)
            XCTAssertEqual(token.requiresRefresh, requiresRefresh)
        }
        XCTAssertTrue(try Self.expired(Self.credential("bullet")).requiresRefresh)
    }

    func testExpiredGameWebTokenAloneDoesNotRequireRefresh() throws {
        let userInfo: UserInfo = try .init(bulletToken: "b", gameWebToken: Self.token(expiresIn: -3_600), version: "1", userAgent: "ua")
        XCTAssertTrue(userInfo.gameWebToken.isRefreshNeeded)
        XCTAssertFalse(userInfo.requiresRefresh)
    }

    func testUserInfoRejectsMalformedGameWebToken() throws {
        let segments: [String] = try Self.token().components(separatedBy: ".")
        let malformed: [String] = [
            "",
            "broken",
            "a.b.c",
            "\(segments[0]).\(segments[1])",
            "\(segments[0]).\("{}".base64EncodedString).\(segments[2])",
        ]
        for gameWebToken in malformed {
            XCTAssertThrowsError(try UserInfo(bulletToken: "b", gameWebToken: gameWebToken, version: "1", userAgent: "ua"), gameWebToken) { error in
                XCTAssertEqual((error as? SPError)?.matches(.Token(.DataCorrupted)), true, "\(error)")
            }
        }
    }

    func testStoredUserInfoWithMalformedGameWebTokenFailsToDecode() throws {
        let data: Data = try JSONEncoder().encode(Self.credential("bullet"))
        var object: [String: Any] = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["gameWebToken"] = "broken"
        let tampered: Data = try JSONSerialization.data(withJSONObject: object)
        XCTAssertThrowsError(try JSONDecoder().decode(UserInfo.self, from: tampered))
    }

    // MARK: - CoopHistoryDetail.Id

    func testResultIdParsesAllComponents() throws {
        let value: String = "CoopHistoryDetail-u-\(Self.nplnUserId):20240531T123456_\(Self.uuidString)"
        let resultId: CoopHistoryDetail.Id = try .init(value.base64EncodedString)
        XCTAssertEqual(resultId.nplnUserId, Self.nplnUserId)
        XCTAssertEqual(resultId.playTime, Date(timeIntervalSince1970: 1_717_158_896))
        XCTAssertEqual(resultId.uuid, UUID(uuidString: Self.uuidString))
    }

    func testResultIdRejectsInvalidBase64() {
        for value in ["", "!!!!", "YWJjZ", "__79", "not base64 at all"] {
            assertInvalidResultId(value)
        }
    }

    func testResultIdRejectsMissingOrMalformedComponents() {
        let user: String = "-u-\(Self.nplnUserId)"
        let time: String = ":20240531T123456"
        let uuid: String = "_\(Self.uuidString)"
        let decoded: [String] = [
            "CoopHistoryDetail",
            "\(time)\(uuid)",
            "\(user)\(uuid)",
            "\(user)\(time)",
            "-u-\(Self.nplnUserId.dropLast())\(time)\(uuid)",
            "-u-\(Self.nplnUserId.uppercased())\(time)\(uuid)",
            "\(user):20240531\(uuid)",
            "\(user):TTTTTTTTTTTTTTT\(uuid)",
            "\(user)\(time)_\(Self.uuidString.dropLast())",
            "\(user)\(time)_\(String(repeating: "-", count: 36))",
            "\(user)\(time)_\(Self.uuidString.uppercased())",
            "\(user)\(time)\(uuid)-trailing",
        ]
        for value in decoded {
            assertInvalidResultId(value.base64EncodedString, value)
        }
    }

    // MARK: - Helpers

    private func assertInvalidResultId(_ value: String, _ message: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try CoopHistoryDetail.Id(value), message ?? value, file: file, line: line) { error in
            XCTAssertEqual((error as? SPError)?.matches(.ResponseSerializationFailed), true, "\(error)", file: file, line: line)
        }
    }

    private func assertGraphQL<T: RequestType>(
        _ query: T,
        hash: String,
        variables: String = "{}",
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let request: URLRequest = try query.asURLRequest()
        XCTAssertEqual(request.httpMethod, "POST", file: file, line: line)
        XCTAssertEqual(request.url?.absoluteString, "https://api.lp1.av5ja.srv.nintendo.net/api/graphql", file: file, line: line)
        XCTAssertEqual(request.url?.host, "api.lp1.av5ja.srv.nintendo.net", file: file, line: line)
        XCTAssertEqual(request.url?.path, "/api/graphql", file: file, line: line)
        XCTAssertEqual(request.timeoutInterval, 5, file: file, line: line)
        // 認証ヘッダーはインターセプターが付与するので、ここには含まれない
        XCTAssertEqual(request.allHTTPHeaderFields, ["Content-Type": "application/json"], file: file, line: line)
        XCTAssertEqual(
            try Self.canonicalBody(request),
            #"{"extensions":{"persistedQuery":{"sha256Hash":"\#(hash)","version":1}},"variables":\#(variables)}"#,
            file: file,
            line: line
        )
    }

    private func assertDispatch<T: DispatchType>(_ query: T, path: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let body: Data = .init(#"{"data":{}}"#.utf8)
        let request: URLRequest = try query.asURLRequest(data: body)
#if targetEnvironment(simulator)
        let host: String = "api.splatnet3.com"
#else
        let host: String = "av5ja-dev.lemonandchan.workers.dev"
#endif
        XCTAssertEqual(request.httpMethod, "POST", file: file, line: line)
        XCTAssertEqual(request.url?.host, host, file: file, line: line)
        XCTAssertEqual(request.url?.path, path, file: file, line: line)
        XCTAssertEqual(request.timeoutInterval, 10, file: file, line: line)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json", file: file, line: line)
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("av5ja/"), true, file: file, line: line)
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"), file: file, line: line)
        XCTAssertEqual(request.httpBody, body, file: file, line: line)
    }

    private static func canonicalBody(_ request: URLRequest) throws -> String {
        let object: Any = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody))
        let data: Data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }
}
