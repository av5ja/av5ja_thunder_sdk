//
//  ScriptAdapterValidatorTests.swift
//  FireboltTests
//
//  Created by tkgstrator on 2027/01/02.
//  Copyright © 2027 Magi, Corporation. All rights reserved.
//

@testable import Firebolt
import Foundation
import XCTest

internal final class ScriptAdapterValidatorTests: XCTestCase {
    private typealias Validator = ScriptAdapterOutputValidator
    private typealias Object = [String: Any]
    private typealias Edit = (inout Object) -> Void

    /// 同梱版の出力と、そこから求めた期待値
    private struct Fixture {
        let output: Data
        let schedules: [CoopScheduleQuery.Schedule]
        let ids: [[CoopHistoryDetail.Id]]
    }

    // MARK: - Result identity

    func testAcceptsBundledOutput() async throws {
        let fixture: Fixture = try await fixture()
        XCTAssertNoThrow(try validate(fixture.output, fixture))
        XCTAssertEqual(fixture.ids.map(\.count), [2, 1])
    }

    func testRejectsMissingExtraAndSwappedResults() async throws {
        let fixture: Fixture = try await fixture()
        try assertRejected(fixture, "missing", history: { Self.editArray(&$0, "results") { $0.removeLast() } })
        try assertRejected(fixture, "extra", history: { Self.editArray(&$0, "results") { $0 += $0.prefix(1) } })
        try assertRejected(fixture, "swapped", history: { Self.editArray(&$0, "results") { $0.reverse() } })
        try assertRejected(fixture, "user") { result in
            Self.edit(&result, "id") { $0["nplnUserId"] = "abcdefghij0123456789" }
        }
        try assertRejected(fixture, "uuid") { result in
            Self.edit(&result, "id") { $0["uuid"] = UUID().uuidString }
        }
        XCTAssertThrowsError(try Validator.validate(results: decode(fixture.output), expectedSchedules: [], expectedIds: []))
    }

    func testRejectsScheduleAndPlayTimeMismatch() async throws {
        let fixture: Fixture = try await fixture()
        try assertRejected(fixture, "play time") { $0["playTime"] = "2020-01-01T00:00:00.000Z" }
        try assertRejected(fixture, "result schedule") { result in
            Self.edit(&result, "schedule") { $0["id"] = "other" }
        }
        try assertRejected(fixture, "history schedule", history: { history in
            Self.edit(&history, "schedule") { $0["id"] = "other" }
        })
    }

    func testRejectsMismatchedHashes() async throws {
        let fixture: Fixture = try await fixture()
        let hash: String = .init(repeating: "0", count: 32)
        try assertRejected(fixture, "result") { $0["hash"] = hash }
        try assertRejected(fixture, "my member") { result in
            Self.edit(&result, "myResult") { $0["hash"] = hash }
        }
        try assertRejected(fixture, "other member") { result in
            Self.edit(&result, "otherResults", at: 0) { $0["hash"] = hash }
        }
        try assertRejected(fixture, "wave") { result in
            Self.edit(&result, "waveDetails", at: 0) { $0["hash"] = hash }
        }
        try assertRejected(fixture, "wave number") { result in
            Self.edit(&result, "waveDetails", at: 0) { $0["id"] = 9 }
        }
    }

    func testRejectsDuplicatePrimaryKeys() async throws {
        let fixture: Fixture = try await fixture()
        try assertRejected(fixture, "member") { result in
            Self.editArray(&result, "otherResults") { $0 += $0.prefix(1) }
        }
        try assertRejected(fixture, "wave") { result in
            Self.editArray(&result, "waveDetails") { $0[1] = $0[0] }
        }
        // 期待値にも同じIDが含まれる場合は、主キーの重複として拒否する
        let duplicated: Fixture = .init(output: fixture.output, schedules: fixture.schedules, ids: [fixture.ids[0] + fixture.ids[0].prefix(1), fixture.ids[1]])
        let output: Data = try edited(fixture.output, history: { Self.editArray(&$0, "results") { $0 += $0.prefix(1) } })
        XCTAssertThrowsError(try validate(output, duplicated)) { error in
            XCTAssertEqual(error as? ScriptAdapterFault, .validationFailed)
        }
    }

    // MARK: - Bounds

    func testRejectsWrongCountLengths() async throws {
        let fixture: Fixture = try await fixture()
        for key in ["bossCounts", "bossKillCounts"] {
            for length in [13, 15] {
                try assertRejected(fixture, "\(key) \(length)") { $0[key] = Array(repeating: 0, count: length) }
            }
        }
        try assertRejected(fixture, "member boss kills") { result in
            Self.edit(&result, "myResult") { $0["bossKillCounts"] = Array(repeating: 0, count: 13) }
        }
        try assertRejected(fixture, "scale") { $0["scale"] = [0, 1] }
        try assertRejected(fixture, "special counts") { result in
            Self.edit(&result, "myResult") { $0["specialCounts"] = [0] }
        }
    }

    func testRejectsNegativeValuesAndWrongMemberFlags() async throws {
        let fixture: Fixture = try await fixture()
        for key in ["ikuraNum", "goldenIkuraNum", "goldenIkuraAssistNum", "dangerRate"] {
            try assertRejected(fixture, key) { $0[key] = -1 }
        }
        for key in ["bossCounts", "bossKillCounts"] {
            try assertRejected(fixture, key) { $0[key] = [-1] + Array(repeating: 0, count: 13) }
        }
        for key in ["ikuraNum", "goldenIkuraNum", "helpCount", "deadCount", "bossKillCountsTotal", "jobScore", "jobRate"] {
            try assertRejected(fixture, "member \(key)") { result in
                Self.edit(&result, "myResult") { $0[key] = -1 }
            }
        }
        for key in ["goldenIkuraPopNum", "goldenIkuraNum", "quotaNum"] {
            try assertRejected(fixture, "wave \(key)") { result in
                Self.edit(&result, "waveDetails", at: 0) { $0[key] = -1 }
            }
        }
        try assertRejected(fixture, "myself") { result in
            Self.edit(&result, "myResult") { $0["isMyself"] = false }
        }
        try assertRejected(fixture, "other is myself") { result in
            Self.edit(&result, "otherResults", at: 0) { $0["isMyself"] = true }
        }
        try assertRejected(fixture, "my boss kills are required") { result in
            Self.edit(&result, "myResult") { $0["bossKillCounts"] = Array(repeating: NSNull(), count: 14) }
        }
    }

    func testFailureWaveAllowsDisconnectedShiftsOnly() async throws {
        let fixture: Fixture = try await fixture()
        func jobResult(isClear: Bool, failureWave: Int) -> Edit {
            { result in
                Self.edit(&result, "jobResult") {
                    $0["isClear"] = isClear
                    $0["failureWave"] = failureWave
                }
            }
        }
        for failureWave in [-1, 1, 3] {
            let output: Data = try edited(fixture.output, result: jobResult(isClear: false, failureWave: failureWave))
            XCTAssertNoThrow(try validate(output, fixture), "\(failureWave)")
        }
        for failureWave in [0, -2] {
            try assertRejected(fixture, "failure wave \(failureWave)", result: jobResult(isClear: false, failureWave: failureWave))
        }
        for failureWave in [-1, 1] {
            try assertRejected(fixture, "clear with \(failureWave)", result: jobResult(isClear: true, failureWave: failureWave))
        }
    }

    // MARK: - Records and histories

    func testRejectsInvalidRecordsAndHistories() async throws {
        let records: Data = try await bundledOutput(.records)
        for (array, key) in [("enemyRecords", "count"), ("stageRecords", "gradePoint")] {
            var root: Object = try object(records)
            Self.edit(&root, array, at: 0) { $0[key] = -1 }
            let response: CoopRecordQuery.Response = try Validator.decode(CoopRecordQuery.Response.self, from: data(root))
            XCTAssertThrowsError(try Validator.validate(records: response), key)
        }

        let histories: Data = try await bundledOutput(.histories)
        let edits: [(String, Edit)] = [
            ("empty schedule id", { Self.edit(&$0, "schedule") { $0["id"] = "" } }),
            ("duplicate result", { Self.editArray(&$0, "results") { $0 += $0.prefix(1) } }),
        ]
        for (name, edit) in edits {
            let output: Data = try edited(histories, history: edit)
            let response: CoopHistoryQuery.Response = try Validator.decode(CoopHistoryQuery.Response.self, from: output)
            XCTAssertThrowsError(try Validator.validate(histories: response), name)
        }
    }

    // MARK: - Helpers

    private static func edit(_ object: inout Object, _ key: String, _ body: Edit) {
        guard var child: Object = object[key] as? Object else {
            return XCTFail(key)
        }
        body(&child)
        object[key] = child
    }

    private static func editArray(_ object: inout Object, _ key: String, _ body: (inout [Any]) -> Void) {
        guard var child: [Any] = object[key] as? [Any], !child.isEmpty else {
            return XCTFail(key)
        }
        body(&child)
        object[key] = child
    }

    private static func edit(_ object: inout Object, _ key: String, at index: Int, _ body: Edit) {
        editArray(&object, key) { array in
            guard var element: Object = array[index] as? Object else {
                return XCTFail(key)
            }
            body(&element)
            array[index] = element
        }
    }

    private func bundledOutput(_ route: ScriptAdapterRoute) async throws -> Data {
        let sandbox: AdapterSandbox = .init()
        addTeardownBlock { sandbox.remove() }
        let engine: ScriptAdapterEngine = sandbox.engine(remoteUpdates: false)
        return try await engine.transform(route: route, rawData: GoldenPayload.data(route), generation: engine.currentGeneration())
    }

    private func fixture() async throws -> Fixture {
        let output: Data = try await bundledOutput(.results)
        let response: Validator.ResultsResponse = try decode(output)
        return .init(output: output, schedules: response.histories.map(\.schedule), ids: response.histories.map { $0.results.map(\.id) })
    }

    private func decode(_ output: Data) throws -> Validator.ResultsResponse {
        try Validator.decode(Validator.ResultsResponse.self, from: output)
    }

    private func validate(_ output: Data, _ fixture: Fixture) throws {
        try Validator.validate(results: decode(output), expectedSchedules: fixture.schedules, expectedIds: fixture.ids)
    }

    private func object(_ data: Data) throws -> Object {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? Object)
    }

    private func data(_ object: Object) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }

    /// 1件目の`history`と、その1件目のリザルトを書き換える
    private func edited(_ output: Data, history: Edit = { _ in }, result: Edit? = nil) throws -> Data {
        var root: Object = try object(output)
        Self.edit(&root, "histories", at: 0) { first in
            if let result {
                Self.edit(&first, "results", at: 0, result)
            }
            history(&first)
        }
        return try data(root)
    }

    private func assertRejected(
        _ fixture: Fixture,
        _ name: String,
        line: UInt = #line,
        history: Edit = { _ in },
        result: Edit? = nil
    ) throws {
        let output: Data = try edited(fixture.output, history: history, result: result)
        // デコードの失敗ではなく、検証で拒否されることを確認する
        let response: Validator.ResultsResponse = try decode(output)
        XCTAssertThrowsError(
            try Validator.validate(results: response, expectedSchedules: fixture.schedules, expectedIds: fixture.ids),
            name,
            line: line
        ) { error in
            XCTAssertEqual(error as? ScriptAdapterFault, .validationFailed, name, line: line)
        }
    }

    private func assertRejected(_ fixture: Fixture, _ name: String, line: UInt = #line, _ result: @escaping Edit) throws {
        try assertRejected(fixture, name, line: line, history: { _ in }, result: result)
    }
}
