@testable import Thunder
import XCTest

internal final class ThunderTests: XCTestCase {
    // MARK: - Known values

    /// `rawValue`から生成した値が、線形探索の結果と一致すること
    private func assertRoundTrip<T: UndefinedRawRepresentable>(
        _ type: T.Type,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws where T.AllCases == [T] {
        XCTAssertFalse(T.allCases.isEmpty, file: file, line: line)
        XCTAssertEqual(Set(T.allCases.map(\.rawValue)).count, T.allCases.count, "Duplicated rawValue", file: file, line: line)
        for (offset, value) in T.allCases.enumerated() {
            let decoded: T = .init(rawValue: value.rawValue)
            // `==`は`rawValue`しか比較しないので、`Undefined`になっていないことを名前で確認する
            XCTAssertEqual(String(describing: decoded), String(describing: value), file: file, line: line)
            XCTAssertEqual(value.index, offset, file: file, line: line)
            XCTAssertEqual(value.id, value.rawValue, file: file, line: line)
        }
        let data: Data = try JSONEncoder().encode(T.allCases)
        XCTAssertEqual(try JSONDecoder().decode([T].self, from: data), T.allCases, file: file, line: line)
    }

    func testKnownKeysRoundTrip() throws {
        try assertRoundTrip(BadgeInfo.Key.self)
        try assertRoundTrip(NamePlateBgInfo.Key.self)
        try assertRoundTrip(GearInfoHead.Key.self)
        try assertRoundTrip(GearInfoClothes.Key.self)
        try assertRoundTrip(GearInfoShoes.Key.self)
        try assertRoundTrip(WeaponInfoMain.Key.self)
        try assertRoundTrip(WeaponInfoSpecial.Key.self)
        try assertRoundTrip(CoopBossInfo.Key.self)
        try assertRoundTrip(CoopEnemyInfo.Key.self)
        try assertRoundTrip(CoopGrade.Key.self)
        try assertRoundTrip(CoopSkinInfo.Key.self)
        try assertRoundTrip(CoopStage.Key.self)
        try assertRoundTrip(Species.self)
    }

    func testKnownIdsRoundTrip() throws {
        try assertRoundTrip(BadgeInfo.Id.self)
        try assertRoundTrip(NamePlateBgInfo.Id.self)
        try assertRoundTrip(GearInfoHead.Id.self)
        try assertRoundTrip(GearInfoClothes.Id.self)
        try assertRoundTrip(GearInfoShoes.Id.self)
        try assertRoundTrip(WeaponInfoMain.Id.self)
        try assertRoundTrip(WeaponInfoSpecial.Id.self)
        try assertRoundTrip(CoopBossInfo.Id.self)
        try assertRoundTrip(CoopEnemyInfo.Id.self)
        try assertRoundTrip(CoopEvent.Id.self)
        try assertRoundTrip(CoopGrade.Id.self)
        try assertRoundTrip(CoopSkinInfo.Id.self)
        try assertRoundTrip(CoopStage.Id.self)
        try assertRoundTrip(CoopWaterLevel.Id.self)
    }

    // MARK: - Unknown values

    private func assertUndefined<T: UndefinedRawRepresentable>(
        _ type: T.Type,
        rawValue: T.RawValue,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let value: T = .init(rawValue: rawValue)
        XCTAssertEqual(value.rawValue, rawValue, file: file, line: line)
        XCTAssertEqual(String(describing: value), String(describing: T.Undefined(rawValue)), file: file, line: line)
        XCTAssertNil(value.index, file: file, line: line)
        let data: Data = try JSONEncoder().encode([value])
        XCTAssertEqual(try JSONDecoder().decode([T].self, from: data), [value], file: file, line: line)
    }

    func testUnknownValuesArePreserved() throws {
        try assertUndefined(BadgeInfo.Key.self, rawValue: "unknown")
        try assertUndefined(BadgeInfo.Key.self, rawValue: "")
        try assertUndefined(BadgeInfo.Id.self, rawValue: .max)
        try assertUndefined(CoopStage.Key.self, rawValue: "unknown")
        try assertUndefined(CoopStage.Id.self, rawValue: .min)
        try assertUndefined(WeaponInfoMain.Key.self, rawValue: "unknown")
        try assertUndefined(WeaponInfoMain.Id.self, rawValue: .max)
        try assertUndefined(NamePlateBgInfo.Key.self, rawValue: "unknown")
        try assertUndefined(NamePlateBgInfo.Id.self, rawValue: .max)
    }

    /// 既知の値を`Undefined`で包んでも、`==`と同様に既知の値として扱われること
    func testUndefinedWithKnownRawValueHasIndex() {
        let value: CoopStage.Id = .Undefined(CoopStage.Id.Shakeup.rawValue)
        XCTAssertEqual(value, .Shakeup)
        XCTAssertEqual(value.index, CoopStage.Id.Shakeup.index)
    }

    // MARK: - Alignment

    /// `Id`から`Key`への変換は位置に依存しているので、ケースの並びが一致していること
    private func assertAligned<T: Compositable>(
        _ type: T.Type,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(
            T.Key.allCases.map({ String(describing: $0) }),
            T.Id.allCases.map({ String(describing: $0) }),
            file: file,
            line: line
        )
    }

    func testKeysAndIdsAreAligned() {
        assertAligned(BadgeInfo.self)
        assertAligned(NamePlateBgInfo.self)
        assertAligned(GearInfoHead.self)
        assertAligned(GearInfoClothes.self)
        assertAligned(GearInfoShoes.self)
        assertAligned(WeaponInfoMain.self)
        assertAligned(WeaponInfoSpecial.self)
        assertAligned(CoopBossInfo.self)
        assertAligned(CoopEnemyInfo.self)
        assertAligned(CoopGrade.self)
        assertAligned(CoopSkinInfo.self)
        assertAligned(CoopStage.self)
    }

    func testAssetURLMatchesBetweenKeyAndId() throws {
        for (key, id) in zip(CoopStage.Key.allCases, CoopStage.Id.allCases) {
            XCTAssertEqual(id.assetURL, key.assetURL)
        }
        for (key, id) in zip(WeaponInfoMain.Key.allCases, WeaponInfoMain.Id.allCases) {
            XCTAssertEqual(id.assetURL, key.assetURL)
        }
        XCTAssertNil(CoopStage.Id.Undefined(.max).assetURL)
        XCTAssertNil(WeaponInfoMain.Id.Undefined(.max).assetURL)

        let assetURL: URL = try XCTUnwrap(CoopStage.Key.Shakeup.assetURL)
        XCTAssertEqual(
            assetURL.path,
            "\(AssetCache.directory.path)/resources/prod/v3/stage_img/icon/high_resolution/\(CoopStage.Key.Shakeup.rawValue).png"
        )
    }

    // MARK: - Thread safety

    func testConcurrentLookups() {
        let ids: [BadgeInfo.Id] = BadgeInfo.Id.allCases
        DispatchQueue.concurrentPerform(iterations: 64, execute: { iteration in
            let id: BadgeInfo.Id = ids[iteration % ids.count]
            XCTAssertEqual(BadgeInfo.Id(rawValue: id.rawValue).index, iteration % ids.count)
            XCTAssertEqual(GearInfoShoes.Id.allCases.last?.index, GearInfoShoes.Id.allCases.count - 1)
        })
    }

    // MARK: - Asset cache

    func testMigrationMovesOnlyLegacyAssets() throws {
        let manager: FileManager = .default
        let root: URL = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: root) }
        let legacy: URL = root.appendingPathComponent("Documents", isDirectory: true)
        for path in ["static/media/a.png", "images/bundled/b.png", "images/mine.png", "default.realm"] {
            let url: URL = legacy.appendingPathComponent(path, isDirectory: false)
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(path.utf8).write(to: url)
        }
        let cache: URL = AssetCache.prepare(root.appendingPathComponent("Caches", isDirectory: true))
        AssetCache.migrate(from: legacy, to: cache)

        XCTAssertTrue(try XCTUnwrap(cache.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup))
        XCTAssertTrue(manager.fileExists(atPath: cache.appendingPathComponent("static/media/a.png").path))
        XCTAssertTrue(manager.fileExists(atPath: cache.appendingPathComponent("images/bundled/b.png").path))
        XCTAssertFalse(manager.fileExists(atPath: legacy.appendingPathComponent("static").path))
        XCTAssertTrue(manager.fileExists(atPath: legacy.appendingPathComponent("images/mine.png").path))
        XCTAssertTrue(manager.fileExists(atPath: legacy.appendingPathComponent("default.realm").path))
    }

    // MARK: - Performance

    /// `Key`と`Id`をそれぞれ10,000回ずつ`rawValue`から引く時間を計測する
    ///
    /// 位置の合計を期待値と比較し、全ての検索が既知の値を返していることを確認する
    private func measureLookups<T: Compositable>(
        _ type: T.Type,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let allKeys: [T.Key.RawValue] = T.Key.allCases.map(\.rawValue)
        let allIds: [T.Id.RawValue] = T.Id.allCases.map(\.rawValue)
        guard !allKeys.isEmpty, allKeys.count == allIds.count else {
            XCTFail("Key and Id must have the same cases", file: file, line: line)
            return
        }
        let offsets: [Int] = (0 ..< 10_000).map({ $0 % allKeys.count })
        let keys: [T.Key.RawValue] = offsets.map({ allKeys[$0] })
        let ids: [T.Id.RawValue] = offsets.map({ allIds[$0] })
        // 初回のテーブル生成は計測に含めない
        XCTAssertEqual(T.Key(rawValue: allKeys[0]).index, 0, file: file, line: line)
        XCTAssertEqual(T.Id(rawValue: allIds[0]).index, 0, file: file, line: line)

        var keyTotal: Int = 0
        var idTotal: Int = 0
        measure({
            keyTotal = keys.reduce(into: 0, { $0 += T.Key(rawValue: $1).index ?? .zero })
            idTotal = ids.reduce(into: 0, { $0 += T.Id(rawValue: $1).index ?? .zero })
        })
        let expected: Int = offsets.reduce(0, +)
        XCTAssertEqual(keyTotal, expected, file: file, line: line)
        XCTAssertEqual(idTotal, expected, file: file, line: line)
    }

    func testBadgeInfoLookupPerformance() {
        measureLookups(BadgeInfo.self)
    }

    func testGearInfoClothesLookupPerformance() {
        measureLookups(GearInfoClothes.self)
    }

    func testNamePlateBgInfoLookupPerformance() {
        measureLookups(NamePlateBgInfo.self)
    }
}
