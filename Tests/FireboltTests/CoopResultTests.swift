//
//  CoopResultTests.swift
//  FireboltTests
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

@testable import Firebolt
import Foundation
import Mudmouth
import XCTest

private struct ResultBody: Decodable {
    struct History: Decodable {
        let schedule: Schedule
        let results: [Result]
    }

    struct Schedule: Decodable {
        let id: String
    }

    struct Result: Decodable {
        let index: Int
    }

    let histories: [History]
}

internal final class CoopResultTests: XCTestCase {
    override func setUp() {
        super.setUp()
        StubURLProtocol.handler = nil
    }

    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    // MARK: - Request construction

    func testDispatchRequestForwardsRawData() throws {
        let data: Data = .init(#"{"b": 0.1, "a": [1, 2]}"#.utf8)
        let request: URLRequest = try CoopHistoryQuery().asURLRequest(data: data)
        XCTAssertEqual(request.httpBody, data)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/v1/histories")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
    }

    func testResultRequestKeepsAllResults() throws {
        let results: [Data] = (0 ..< 3).map { Data(#"{"index":\#($0)}"#.utf8) }
        let request: URLRequest = try CoopResultQuery(histories: [.init(schedule: Self.schedule(id: "s"), results: results)]).asURLRequest()
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body: ResultBody = try JSONDecoder().decode(ResultBody.self, from: XCTUnwrap(request.httpBody))
        XCTAssertEqual(body.histories.map(\.schedule.id), ["s"])
        XCTAssertEqual(body.histories.first?.results.map(\.index), [0, 1, 2])
    }

    func testResultRequestRejectsMalformedResults() {
        for malformed in ["", "{", "[]"] {
            let query: CoopResultQuery = .init(histories: [.init(schedule: Self.schedule(id: "s"), results: [Data("{}".utf8), Data(malformed.utf8)])])
            XCTAssertThrowsError(try query.asURLRequest()) { error in
                XCTAssertEqual(error as? SPError, .EncodingFailed)
            }
        }
    }

    // MARK: - Bulk fetching

    func testConcurrentMapLimitsConcurrencyAndPreservesOrder() async throws {
        let state: Locked<(running: Int, peak: Int)> = .init((0, 0))
        let results: [Int] = try await (0 ..< 20).concurrentMap(maxConcurrentTasks: 3) { value in
            state.withValue {
                $0.running += 1
                $0.peak = max($0.peak, $0.running)
            }
            try await Task.sleep(nanoseconds: UInt64((20 - value) * 1_000_000))
            state.withValue { $0.running -= 1 }
            return value * 2
        }
        XCTAssertEqual(results, (0 ..< 20).map { $0 * 2 })
        XCTAssertEqual(state.withValue { $0.peak }, 3)
    }

    func testConcurrentMapPropagatesFailure() async {
        do {
            _ = try await (0 ..< 10).concurrentMap(maxConcurrentTasks: 3) { value in
                if value == 4 {
                    throw StoreError()
                }
                return value
            }
            XCTFail("must throw")
        } catch {
            XCTAssertTrue(error is StoreError)
        }
    }

    func testLocalPayloadUsesFractionalSecondsAndRejectsMalformedResults() throws {
        let schedule: CoopScheduleQuery.Schedule = .init(
            id: "s",
            startTime: .init(timeIntervalSince1970: 0),
            endTime: nil,
            mode: .REGULAR,
            rule: .REGULAR,
            stageId: .init(rawValue: 1),
            bossId: nil,
            weaponList: [],
            rareWeapons: []
        )
        // 対になっていないサロゲートを含むリザルトも、そのまま埋め込む
        let result = #"{"name":"\ud800"}"#
        let payload: Data = try CoopResultQuery(histories: [.init(schedule: schedule, results: [Data(result.utf8)])]).encodeLocalPayload()
        let text: String = try XCTUnwrap(String(data: payload, encoding: .utf8))
        XCTAssertTrue(text.contains("\"startTime\":\"1970-01-01T00:00:00.000Z\""), text)
        XCTAssertTrue(text.contains("\"results\":[\(result)]"), text)
        for malformed in ["", "{", "[]"] {
            let query: CoopResultQuery = .init(histories: [.init(schedule: schedule, results: [Data(malformed.utf8)])])
            XCTAssertThrowsError(try query.encodeLocalPayload()) { error in
                XCTAssertEqual(error as? SPError, .EncodingFailed)
            }
        }
    }

    func testLocalPayloadAcceptsOnlySingleJSONObject() throws {
        func payload(_ result: String) throws -> Data {
            try CoopResultQuery(histories: [.init(schedule: Self.schedule(id: "s"), results: [Data(result.utf8)])]).encodeLocalPayload()
        }
        let accepted: [String] = [
            #"{"name":"\uD83D"}"#, #"{"name":"\uD83Dabc"}"#, #"{"name":"\uDE00\uD83D"}"#, #"{"name":"\uD83D\uD83D\uDE00"}"#,
            #"{"name":"\uD83D\n\\uD83D"}"#, #" {"\ud83d":{}} "#, #"{"name":"\uD83D\uDE00"}"#, "{}",
        ]
        for result in accepted {
            // 元のバイト列を変更せずに埋め込む
            XCTAssertNotNil(try payload(result).range(of: Data("\"results\":[\(result)]".utf8)), result)
        }
        let rejected: [String] = [
            "{invalid}", "{}, {}", "{}{}", #"{"a":"\uD83D"}, {}"#, #"{"a":"\uD83D}"#, #"{"a":"\uD83"}"#, #"{"a":\uD83D}"#,
            #"{"a":1}], "b": [{}"#, "{\u{0}}",
        ]
        for result in rejected {
            XCTAssertThrowsError(try payload(result), result) { XCTAssertEqual($0 as? SPError, .EncodingFailed) }
        }
    }

    func testCoopResultsAreTransformedLocallyInOrder() async throws {
        let ids: [CoopHistoryDetail.Id] = (0 ..< 9).map { Self.resultId(playTime: 1_000 + $0) }
        let excluded: CoopHistoryDetail.Id = Self.resultId(playTime: 999)
        let historyData: Data = try Self.historiesPayload([Array(ids[0 ..< 4]), [excluded], Array(ids[4 ..< 9])])
        let details: [String: Data] = try .init(uniqueKeysWithValues: ids.map { id in
            try (id.id, GoldenPayload.detail(playTime: id.playTime, uuid: id.uuid))
        })
        let server: StubServer = .init()
        server.install(splatNet: { request in
            .success((200, request.detailId.flatMap { details[$0] } ?? historyData))
        })
        let firebolt: Firebolt = try Self.firebolt()
        let histories = try await firebolt.getCoopHistory()
        // 最初のリザルトはlastPlayedTimeと同時刻なので除外される
        let response = try await firebolt.getCoopResults(lastPlayedTime: .init(timeIntervalSince1970: 1_000))
        XCTAssertEqual(response.histories.map(\.schedule.id), histories.histories.map(\.schedule.id))
        XCTAssertEqual(response.histories.map { $0.results.map(\.id.uuid) }, [ids[1 ..< 4].map(\.uuid), [], ids[4 ..< 9].map(\.uuid)])
        XCTAssertTrue(server.requests.allSatisfy(\.isSplatNet3), "\(server.paths)")
        XCTAssertEqual(server.requests.compactMap(\.detailId).count, 8)
    }

    // MARK: - Persisted query and cancellation

    func testPersistedQueryNotFoundRefreshesHashBeforeFanningOut() async throws {
        let sandbox: AdapterSandbox = .init()
        addTeardownBlock { sandbox.remove() }
        let oldHash: String = SHA256Hash.CoopHistoryDetailQuery.rawValue
        let newHash: String = .init(repeating: "a", count: 64)
        let server: StubServer = .init()
        server.install(splatNet: try Self.rejectingDetailHash(oldHash))
        let script: Data = try AdapterRelease.script("1.1.0", replacing: [(oldHash, newHash)])
        try AdapterRelease(version: "1.1.0", script: script).publish(to: server)
        let firebolt: Firebolt = try Self.firebolt(store: MemoryStore(Self.credential("token")), adapterEngine: .init(store: sandbox.store()))
        let response = try await firebolt.getCoopResults()
        XCTAssertEqual(response.histories.map(\.results.count), [2, 1])
        let hashes: [String] = server.requests.filter { $0.detailId != nil }.compactMap(\.queryHash)
        XCTAssertEqual(hashes, [oldHash, newHash, newHash, newHash])
    }

    func testPersistedQueryNotFoundWithoutUpdateFailsBeforeFanningOut() async throws {
        let server: StubServer = .init()
        server.install(splatNet: try Self.rejectingDetailHash(SHA256Hash.CoopHistoryDetailQuery.rawValue))
        do {
            _ = try await Self.firebolt().getCoopResults()
            XCTFail("must throw")
        } catch SPError.DecodingFailed {}
        XCTAssertEqual(server.requests.compactMap(\.detailId).count, 1)
    }

    func testCancellationOfCoopResultsIsPreserved() async throws {
        let started: XCTestExpectation = expectation(description: "detail requested")
        let golden: StubURLProtocol.Handler = try Self.goldenSplatNet()
        StubURLProtocol.handler = { request in
            guard request.detailId != nil else {
                return golden(request)
            }
            started.fulfill()
            return nil
        }
        let firebolt: Firebolt = try Self.firebolt()
        let task: Task<Int, any Error> = .init {
            try await firebolt.getCoopResults().histories.count
        }
        await fulfillment(of: [started], timeout: 10)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("must throw")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
    }

    // MARK: - Helpers

    private static func resultId(playTime: Int) -> CoopHistoryDetail.Id {
        .init(nplnUserId: "goldenuser0000000001", playTime: .init(timeIntervalSince1970: TimeInterval(playTime)), uuid: UUID())
    }

    /// 指定したハッシュの詳細の取得には`PersistedQueryNotFound`を返す
    private static func rejectingDetailHash(_ hash: String) throws -> StubURLProtocol.Handler {
        let golden: StubURLProtocol.Handler = try goldenSplatNet()
        return { request in
            guard request.detailId != nil, request.queryHash == hash else {
                return golden(request)
            }
            return .success((200, Data(#"{"errors":[{"message":"PersistedQueryNotFound"}]}"#.utf8)))
        }
    }

    /// グループごとに開始時刻が異なる、SplatNet3の履歴のレスポンス
    private static func historiesPayload(_ groups: [[CoopHistoryDetail.Id]]) throws -> Data {
        let weapon: [String: Any] = ["image": ["url": "https://example.com/6e58a0747ab899badcb6f351512c6034e0a49bd6453281f32c7f550a2132fd65_0.png"]]
        let nodes: [[String: Any]] = groups.enumerated().map { index, ids in
            let details: [[String: Any]] = ids.map { id in
                ["id": id.id, "weapons": [weapon], "coopStage": ["id": "CoopStage-1".base64EncodedString]]
            }
            return [
                "startTime": "2027-01-0\(index + 1)T00:00:00Z",
                "endTime": "2027-01-0\(index + 2)T00:00:00Z",
                "mode": "REGULAR",
                "rule": "REGULAR",
                "historyDetails": ["nodes": details],
            ]
        }
        return try JSONSerialization.data(withJSONObject: ["data": ["coopResult": ["historyGroups": ["nodes": nodes]]]])
    }
}
