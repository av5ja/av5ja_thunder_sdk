//
//  ScriptAdapterOutputValidator.swift
//  Firebolt
//
//  Created by tkgstrator on 2027/01/02.
//  Copyright © 2027 Magi, Corporation. All rights reserved.
//

import CryptoKit
import Foundation
import QuantumLeapLogging
import Thunder

/// 署名の検証に利用する公開鍵
internal struct PinnedKey: Sendable {
    /// リリース用の公開鍵。空の場合は署名を検証できないので、リモート更新は行われない
    ///
    /// RFC 8032のテストベクターなど、秘密鍵が公開されている鍵を追加してはならない
    static let production: [PinnedKey] = [
        .init(id: "prod-2027-01", rawPublicKeyBase64: "ebnt1zjaUwgD7rPysftE/RcR4Y6O3EzVJ/Wg22VcVYU="),
    ]

    let id: String
    let rawPublicKeyBase64: String
}

/// マニフェストとスクリプトの署名・ハッシュ・互換性を検証する
internal struct ScriptAdapterVerifier {
    let pinnedKeys: [PinnedKey]
    let sdkVersion: String
    /// `scriptURL`はこのURLと同じオリジンだけを許可する
    let manifestURL: URL

    func verify(_ manifest: ScriptAdapterManifest) throws -> (version: SemVer, scriptURL: URL) {
        guard manifest.manifestVersion == ScriptAdapterManifest.supportedManifestVersion,
              manifest.schemaVersion == ScriptAdapterManifest.supportedSchemaVersion,
              manifest.publishedAt.isRFC3339,
              manifest.scriptSHA256.isLowercaseSHA256,
              (1 ... BoundedBytesFetcher.maximumScriptBytes).contains(manifest.scriptSize),
              let version: SemVer = .init(manifest.version),
              let minSDKVersion: SemVer = .init(manifest.minSDKVersion),
              let sdkVersion: SemVer = .init(sdkVersion),
              minSDKVersion <= sdkVersion,
              let scriptURL: URL = .init(string: manifest.scriptURL),
              ThunderEndpoint.isAllowedAdapterURL(scriptURL, manifestURL: manifestURL)
        else {
            throw ScriptAdapterFault.invalidManifest
        }
        guard let key: PinnedKey = pinnedKeys.first(where: { $0.id == manifest.keyId }),
              let rawKey: Data = .init(base64Encoded: key.rawPublicKeyBase64),
              let publicKey: Curve25519.Signing.PublicKey = try? .init(rawRepresentation: rawKey),
              let signature: Data = .init(base64Encoded: manifest.signature),
              try publicKey.isValidSignature(signature, for: manifest.canonicalSigningPayload())
        else {
            throw ScriptAdapterFault.invalidSignature
        }
        return (version, scriptURL)
    }

    func verify(_ script: Data, manifest: ScriptAdapterManifest) throws {
        guard script.count == manifest.scriptSize, script.sha256HexString == manifest.scriptSHA256 else {
            throw ScriptAdapterFault.invalidSignature
        }
    }
}

/// 同梱のスクリプトとゴールデンデータ
internal struct ScriptAdapterResources: Sendable {
    /// SwiftPMの`.copy`の指定によって配置が変わるので、どちらの配置でも読み込めるようにする
    static let bundled: Self = .init(
        script: { try load("splatnet3-adapter", extension: "js", directories: [nil, "Resources"]) },
        golden: { try load($0.rawValue, extension: "json", directories: ["Golden", "Resources/Golden"]) }
    )

    let script: @Sendable () throws -> Data
    let golden: @Sendable (ScriptAdapterRoute) throws -> Data

    private static func load(_ name: String, extension fileExtension: String, directories: [String?]) throws -> Data {
        for directory in directories {
            if let url: URL = Bundle.module.url(forResource: name, withExtension: fileExtension, subdirectory: directory),
               let data: Data = try? Data(contentsOf: url) {
                return data
            }
        }
        throw ScriptAdapterFault.bundledResourceUnavailable
    }
}

/// 有効化する前に、全てのルートを本番と同じ経路で検証する
internal enum ScriptAdapterSmokeTest {
    private struct ResultsInput: Decodable {
        struct History: Decodable {
            let schedule: CoopScheduleQuery.Schedule
            let results: [Detail]
        }

        struct Detail: Decodable {
            struct Payload: Decodable {
                struct Identifier: Decodable {
                    let id: String
                }

                let coopHistoryDetail: Identifier
            }

            let data: Payload
        }

        let histories: [History]
    }

    static func run(on executor: JSCExecutor, resources: ScriptAdapterResources) async throws {
        for route in ScriptAdapterRoute.allCases {
            let input: Data = try resources.golden(route)
            guard let json: String = .init(data: input, encoding: .utf8) else {
                throw ScriptAdapterFault.bundledResourceUnavailable
            }
            let output: Data = try await executor.transform(route: route, json: json, timeout: 5)
            try validate(output, route: route, input: input)
        }
    }

    private static func validate(_ output: Data, route: ScriptAdapterRoute, input: Data) throws {
        typealias Validator = ScriptAdapterOutputValidator
        switch route {
        case .records:
            try Validator.validate(records: Validator.decode(CoopRecordQuery.Response.self, from: output))
        case .histories:
            try Validator.validate(histories: Validator.decode(CoopHistoryQuery.Response.self, from: output))
        case .results:
            // 期待値はJSを経由せずに入力から直接求める
            let expected: [ResultsInput.History] = try Validator.decode(ResultsInput.self, from: input).histories
            try Validator.validate(
                results: Validator.decode(Validator.ResultsResponse.self, from: output),
                expectedSchedules: expected.map(\.schedule),
                expectedIds: expected.map { try $0.results.map { try .init($0.data.coopHistoryDetail.id) } }
            )
        case .weaponRecords:
            _ = try Validator.decode(WeaponRecordQuery.Response.self, from: output)
        }
    }
}

/// アダプターの出力をRealmに保存する前に検証する。JSの計算結果は信用せず、ハッシュは全てSwiftで再計算する
internal enum ScriptAdapterOutputValidator {
    typealias ResultsResponse = CoopResultQuery.Response<CoopHistoryDetailQuery.Response>

    private static let enemyCount: Int = 14

    /// デコードする。`DecodingError`には入力の値が含まれうるので、固定のエラーに置き換える
    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder(dateDecodingStrategy: .atom).decode(type, from: data)
        } catch {
            throw ScriptAdapterFault.invalidOutput
        }
    }

    static func validate(records: CoopRecordQuery.Response) throws {
        for record in records.enemyRecords {
            try require(isNonNegative(record.count), "enemy_count")
        }
        for record in records.stageRecords {
            try require(record.gradePoint >= 0, "stage_grade_point")
            try require(isNonNegative(record.goldenIkuraNum), "stage_golden_ikura")
            try require(isNonNegative(record.rank), "stage_rank")
        }
    }

    static func validate(histories: CoopHistoryQuery.Response) throws {
        for history in histories.histories {
            try require(!history.schedule.id.isEmpty, "schedule_id")
            try require(history.results.allSatisfy { !$0.nplnUserId.isEmpty }, "history_user")
            try require(Set(history.results.map(key)).count == history.results.count, "history_duplicate")
        }
    }

    static func validate(
        results: ResultsResponse,
        expectedSchedules: [CoopScheduleQuery.Schedule],
        expectedIds: [[CoopHistoryDetail.Id]]
    ) throws {
        try require(expectedSchedules.count == expectedIds.count, "expected_count")
        try require(results.histories.count == expectedSchedules.count, "history_count")
        var seenResultHashes: Set<String> = []
        for (history, (schedule, ids)) in zip(results.histories, zip(expectedSchedules, expectedIds)) {
            try require(history.schedule.id == schedule.id, "schedule_mismatch")
            try require(history.results.count == ids.count, "result_count")
            try require(history.results.map { key($0.id) } == ids.map(key), "result_ids")
            for result in history.results {
                try require(result.schedule.id == schedule.id, "result_schedule")
                try require(seenResultHashes.insert(result.hash).inserted, "result_duplicate")
                try validate(result)
            }
        }
    }

    private static func validate(_ result: CoopHistoryDetailQuery.Response) throws {
        let prefix = "\(unixTime(result.id.playTime))-\(result.id.uuid.uuidString.lowercased())"
        try require(result.playTime == result.id.playTime, "result_play_time")
        try require(result.hash == md5(prefix), "result_hash")
        try require(result.scale.count == 3 && result.scale.allSatisfy(isNonNegative), "result_scale")
        for counts in [result.bossCounts, result.bossKillCounts] {
            try require(counts.count == enemyCount && counts.allSatisfy { $0 >= 0 }, "result_boss_counts")
        }
        try require(min(result.ikuraNum, result.goldenIkuraNum, result.goldenIkuraAssistNum) >= 0, "result_ikura")
        try require(isNonNegative(result.dangerRate), "result_danger_rate")
        if let failureWave: Int = result.jobResult.failureWave {
            try require(!result.jobResult.isClear && (failureWave >= 1 || failureWave == -1), "result_failure_wave")
        }
        try require(result.myResult.isMyself && result.otherResults.allSatisfy { !$0.isMyself }, "member_myself")
        try require(result.myResult.bossKillCounts.allSatisfy { $0 != nil }, "member_my_boss_kills")

        var seenMemberHashes: Set<String> = []
        for member in result.members {
            try require(seenMemberHashes.insert(member.hash).inserted, "member_duplicate")
            try validate(member, prefix: prefix, waveCount: result.waveDetails.count)
        }

        var seenWaveHashes: Set<String> = []
        var seenWaveIds: Set<Int> = []
        for wave in result.waveDetails {
            try require(seenWaveHashes.insert(wave.hash).inserted && seenWaveIds.insert(wave.id).inserted, "wave_duplicate")
            try validate(wave, prefix: prefix)
        }
    }

    private static func validate(_ member: CoopHistoryDetailQuery.MemberResult, prefix: String, waveCount: Int) throws {
        try require(!member.nplnUserId.isEmpty, "member_user")
        try require(member.hash == md5("\(prefix)-\(member.nplnUserId)"), "member_hash")
        try require(member.bossKillCounts.count == enemyCount && member.bossKillCounts.allSatisfy(isNonNegative), "member_boss_kills")
        try require(member.specialCounts.count == waveCount && member.specialCounts.allSatisfy { $0 >= 0 }, "member_special_counts")
        let counts: [Int] = [
            member.ikuraNum,
            member.goldenIkuraNum,
            member.goldenIkuraAssistNum,
            member.helpCount,
            member.deadCount,
            member.bossKillCountsTotal,
        ]
        try require(counts.allSatisfy { $0 >= 0 }, "member_counts")
        let points: [Int?] = [member.gradePoint, member.smellMeter, member.jobBonus, member.jobScore, member.kumaPoint]
        try require(points.allSatisfy(isNonNegative) && isNonNegative(member.jobRate), "member_points")
    }

    private static func validate(_ wave: CoopHistoryDetailQuery.WaveResult, prefix: String) throws {
        try require(wave.id >= 1, "wave_id")
        try require(wave.hash == md5("\(prefix)-\(wave.id)"), "wave_hash")
        try require(wave.goldenIkuraPopNum >= 0, "wave_golden_ikura_pop")
        try require(isNonNegative(wave.quotaNum) && isNonNegative(wave.goldenIkuraNum), "wave_golden_ikura")
    }

    /// `check`は固定の文字列だけを受け付けるので、ログに値が含まれることはない
    private static func require(_ condition: Bool, _ check: StaticString) throws {
        guard condition else {
            Logger.error("\(ScriptAdapterFault.validationFailed.code): \(check)")
            throw ScriptAdapterFault.validationFailed
        }
    }

    private static func isNonNegative(_ value: Int?) -> Bool {
        value.map { $0 >= 0 } ?? true
    }

    private static func isNonNegative(_ value: Decimal?) -> Bool {
        value.map { !$0.isNaN && $0 >= 0 } ?? true
    }

    private static func unixTime(_ date: Date) -> Int64 {
        Int64(date.timeIntervalSince1970.rounded())
    }

    /// `playTime`はミリ秒まで比較する
    private static func key(_ id: CoopHistoryDetail.Id) -> String {
        "\(id.nplnUserId):\(Int64((id.playTime.timeIntervalSince1970 * 1_000).rounded())):\(id.uuid.uuidString)"
    }

    private static func md5(_ value: String) -> String {
        Insecure.MD5.hash(data: Data(value.utf8)).hexString
    }
}

private extension String {
    /// `2027-01-02T00:00:00Z`。存在しない日時は拒否する
    var isRFC3339: Bool {
        let pattern = #"\A(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.\d{1,9})?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)\z"#
        let parts: [Int] = capture(pattern: pattern, group: [1, 2, 3, 4, 5, 6]).compactMap { Int($0) }
        guard parts.count == 6 else {
            return false
        }
        return DateComponents(
            calendar: .init(identifier: .gregorian),
            timeZone: .gmt,
            year: parts[0],
            month: parts[1],
            day: parts[2],
            hour: parts[3],
            minute: parts[4],
            second: parts[5]
        ).isValidDate
    }
}
