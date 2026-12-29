//
//  ThunderCoverageTests.swift
//  ThunderTests
//
//  Created by tkgstrator on 2026/12/29.
//

@testable import Thunder
import XCTest

internal final class ThunderCoverageTests: XCTestCase {
    // MARK: - Helpers

    /// 全てのケースが`rawValue`単体としてエンコードされ、同じケースにデコードされること
    private func assertCodableRoundTrip<T: UndefinedRawRepresentable>(
        _ type: T.Type,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws where T.RawValue: Codable {
        XCTAssertFalse(T.allCases.isEmpty, "\(T.self)", file: file, line: line)
        let encoder: JSONEncoder = .init()
        let decoder: JSONDecoder = .init()
        for value in T.allCases {
            let data: Data = try encoder.encode(value)
            XCTAssertEqual(data, try encoder.encode(value.rawValue), file: file, line: line)
            let decoded: T = try decoder.decode(T.self, from: data)
            XCTAssertEqual(decoded.rawValue, value.rawValue, file: file, line: line)
            // `==`は`rawValue`しか比較しないので、`Undefined`になっていないことを名前で確認する
            XCTAssertEqual(String(describing: decoded), String(describing: value), file: file, line: line)
        }
    }

    private func assertStringEnum<T: RawRepresentable & CaseIterable & Codable & Identifiable & Equatable>(
        _ type: T.Type,
        rawValues: [String],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws where T.RawValue == String, T.ID == String {
        XCTAssertEqual(T.allCases.map(\.rawValue), rawValues, file: file, line: line)
        for value in T.allCases {
            let data: Data = try JSONEncoder().encode(value)
            XCTAssertEqual(data, try JSONEncoder().encode(value.rawValue), file: file, line: line)
            XCTAssertEqual(try JSONDecoder().decode(T.self, from: data), value, file: file, line: line)
            XCTAssertEqual(T(rawValue: value.rawValue), value, file: file, line: line)
            XCTAssertEqual(value.id, value.rawValue, file: file, line: line)
        }
        // `Undefined`を持たない型は未知の値を受け付けない
        for unknown in ["", "UNKNOWN", "-1"] {
            XCTAssertNil(T(rawValue: unknown), file: file, line: line)
            let data: Data = try JSONEncoder().encode(unknown)
            XCTAssertThrowsError(try JSONDecoder().decode(T.self, from: data), file: file, line: line)
        }
    }

    /// 未知の値が`Undefined`としてデコードされ、同じ値に再エンコードされること
    private func assertUndefinedRoundTrip<T: UndefinedRawRepresentable>(
        _ type: T.Type,
        rawValues: [T.RawValue],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws where T.RawValue: Codable {
        let encoder: JSONEncoder = .init()
        for rawValue in rawValues {
            let data: Data = try encoder.encode(rawValue)
            let decoded: T = try JSONDecoder().decode(T.self, from: data)
            XCTAssertEqual(String(describing: decoded), String(describing: T.Undefined(rawValue)), file: file, line: line)
            XCTAssertEqual(decoded.rawValue, rawValue, file: file, line: line)
            XCTAssertEqual(decoded.id, rawValue, file: file, line: line)
            XCTAssertNil(decoded.index, file: file, line: line)
            XCTAssertEqual(try encoder.encode(decoded), data, file: file, line: line)
        }
    }

    private func assertUnique<Value: Hashable>(
        _ values: [Value],
        name: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertFalse(values.isEmpty, name, file: file, line: line)
        let duplicates: [Value] = Dictionary(grouping: values, by: { $0 }).filter({ $0.value.count > 1 }).map(\.key)
        XCTAssertTrue(duplicates.isEmpty, "\(name) has duplicated rawValue: \(duplicates)", file: file, line: line)
    }

    private func assertUniqueRawValues<T: Compositable>(
        _ type: T.Type,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        assertUnique(T.Key.allCases.map(\.rawValue), name: "\(T.self).Key", file: file, line: line)
        assertUnique(T.Id.allCases.map(\.rawValue), name: "\(T.self).Id", file: file, line: line)
    }

    // MARK: - Codable

    func testCoopModeAndRuleCodableRoundTrip() throws {
        try assertStringEnum(CoopMode.self, rawValues: ["REGULAR", "LIMITED", "PRIVATE_CUSTOM", "PRIVATE_SCENARIO"])
        try assertStringEnum(CoopRule.self, rawValues: ["REGULAR", "BIG_RUN", "TEAM_CONTEST"])
    }

    func testCoopEventAndWaterLevelCodableRoundTrip() throws {
        XCTAssertEqual(CoopEvent.Id.allCases.map(\.rawValue), Array(0 ... 8))
        XCTAssertEqual(CoopWaterLevel.Id.allCases.map(\.rawValue), Array(0 ... 2))
        try assertCodableRoundTrip(CoopEvent.Id.self)
        try assertCodableRoundTrip(CoopWaterLevel.Id.self)
    }

    func testCoopInfoCodableRoundTrip() throws {
        try assertCodableRoundTrip(CoopGrade.Key.self)
        try assertCodableRoundTrip(CoopGrade.Id.self)
        try assertCodableRoundTrip(CoopBossInfo.Key.self)
        try assertCodableRoundTrip(CoopBossInfo.Id.self)
        try assertCodableRoundTrip(CoopEnemyInfo.Key.self)
        try assertCodableRoundTrip(CoopEnemyInfo.Id.self)
        try assertCodableRoundTrip(CoopSkinInfo.Key.self)
        try assertCodableRoundTrip(CoopSkinInfo.Id.self)
    }

    func testWeaponInfoCodableRoundTrip() throws {
        try assertCodableRoundTrip(WeaponInfoMain.Key.self)
        try assertCodableRoundTrip(WeaponInfoMain.Id.self)
        try assertCodableRoundTrip(WeaponInfoSpecial.Key.self)
        try assertCodableRoundTrip(WeaponInfoSpecial.Id.self)
    }

    func testSpeciesCodableRoundTrip() throws {
        XCTAssertEqual(Species.allCases.map(\.rawValue), ["INKLING", "OCTOLING"])
        try assertCodableRoundTrip(Species.self)
    }

    // MARK: - Duplicated rawValue

    func testRawValuesAreUnique() {
        assertUniqueRawValues(BadgeInfo.self)
        assertUniqueRawValues(GearInfoHead.self)
        assertUniqueRawValues(GearInfoClothes.self)
        assertUniqueRawValues(GearInfoShoes.self)
        assertUniqueRawValues(NamePlateBgInfo.self)
        assertUniqueRawValues(WeaponInfoMain.self)
        assertUniqueRawValues(CoopStage.self)
    }

    // MARK: - LocalizedType

    func testLocalizedTypeCases() {
        XCTAssertFalse(LocalizedType.allCases.isEmpty)
        assertUnique(LocalizedType.allCases.map(\.rawValue), name: "LocalizedType")
        for value in LocalizedType.allCases {
            XCTAssertEqual(value.id, value.rawValue)
            XCTAssertEqual(LocalizedType(rawValue: value.rawValue), value)
        }
    }

    func testLocalizedTypeDescriptionIsNotEmpty() {
        // `CommonColonRule`は中国語では意図的に空文字なので、実行環境の言語に依存しないように除外する
        for value in LocalizedType.allCases where value != .CommonColonRule {
            XCTAssertFalse(value.description.isEmpty, "\(value.rawValue) has an empty description")
        }
    }

    // MARK: - Unknown values

    func testUnknownStringValuesRoundTrip() throws {
        // 大文字小文字や前後の空白が違う値は既知の値として扱わない
        let rawValues: [String] = ["", " ", "-1", "unknown", "inkling", " INKLING", "未知の値"]
        try assertUndefinedRoundTrip(Species.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(BadgeInfo.Key.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(GearInfoHead.Key.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(GearInfoClothes.Key.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(GearInfoShoes.Key.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(NamePlateBgInfo.Key.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(WeaponInfoMain.Key.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(WeaponInfoSpecial.Key.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(CoopBossInfo.Key.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(CoopEnemyInfo.Key.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(CoopGrade.Key.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(CoopSkinInfo.Key.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(CoopStage.Key.self, rawValues: rawValues)
    }

    func testUnknownIntValuesRoundTrip() throws {
        // -1, -2, -999は既知の値として使われているので避ける
        let rawValues: [Int] = [.min, -123_456_789, -998, -3, 123_456_789, .max]
        try assertUndefinedRoundTrip(BadgeInfo.Id.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(GearInfoHead.Id.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(GearInfoClothes.Id.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(GearInfoShoes.Id.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(NamePlateBgInfo.Id.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(WeaponInfoMain.Id.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(WeaponInfoSpecial.Id.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(CoopBossInfo.Id.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(CoopEnemyInfo.Id.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(CoopEvent.Id.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(CoopGrade.Id.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(CoopSkinInfo.Id.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(CoopStage.Id.self, rawValues: rawValues)
        try assertUndefinedRoundTrip(CoopWaterLevel.Id.self, rawValues: rawValues)
    }

    // MARK: - AssetCache

    func testAssetCacheDirectoryIsUnderCaches() throws {
        let directory: URL = AssetCache.directory
        let caches: URL = try XCTUnwrap(FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first)
        XCTAssertTrue(directory.isFileURL)
        XCTAssertFalse(directory.path.isEmpty)
        XCTAssertEqual(directory.lastPathComponent, "ThunderSDK")
        XCTAssertEqual(directory.deletingLastPathComponent().standardizedFileURL.path, caches.standardizedFileURL.path)
        XCTAssertTrue(try XCTUnwrap(directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory))
    }
}
