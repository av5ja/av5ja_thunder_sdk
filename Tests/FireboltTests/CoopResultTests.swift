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

    func testCoopResultsAreSentInOrder() async throws {
        let ids: [CoopHistoryDetail.Id] = (0 ..< 9).map { index in
            .init(nplnUserId: "abcdefghij0123456789", playTime: .init(timeIntervalSince1970: TimeInterval(1_000 + index)), uuid: UUID())
        }
        let histories: CoopHistoryQuery.Response = .init(histories: [
            .init(schedule: Self.schedule(id: "a"), results: Array(ids[0 ..< 4])),
            .init(schedule: Self.schedule(id: "b"), results: []),
            .init(schedule: Self.schedule(id: "c"), results: Array(ids[4 ..< 9])),
        ])
        let historyData: Data = try JSONEncoder(dateEncodingStrategy: .atom).encode(histories)
        let sent: Locked<Data?> = .init(nil)
        StubURLProtocol.handler = { request in
            let body: Data = request.bodyData
            if request.isSplatNet3 {
                let index: Int? = ids.firstIndex(where: { body.contains(Data($0.id.utf8)) })
                return .success((200, Data(#"{"index":\#(index ?? -1)}"#.utf8)))
            }
            if request.url?.path == "/v1/histories" {
                return .success((200, historyData))
            }
            sent.withValue { $0 = body }
            return .success((200, Data(#"{"histories":[]}"#.utf8)))
        }
        // 最初のリザルトはlastPlayedTimeと同時刻なので除外される
        let response = try await Self.firebolt().getCoopResults(lastPlayedTime: .init(timeIntervalSince1970: 1_000))
        XCTAssertTrue(response.histories.isEmpty)
        let body: ResultBody = try JSONDecoder().decode(ResultBody.self, from: XCTUnwrap(sent.withValue { $0 }))
        XCTAssertEqual(body.histories.map(\.schedule.id), ["a", "b", "c"])
        XCTAssertEqual(body.histories.map { $0.results.map(\.index) }, [[1, 2, 3], [], [4, 5, 6, 7, 8]])
    }
}
