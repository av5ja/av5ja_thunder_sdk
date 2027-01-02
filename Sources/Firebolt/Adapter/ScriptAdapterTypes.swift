//
//  ScriptAdapterTypes.swift
//  Firebolt
//
//  Created by tkgstrator on 2027/01/02.
//  Copyright © 2027 Magi, Corporation. All rights reserved.
//

import CryptoKit
import Foundation
import Mudmouth

/// アダプターの`transform`に渡すルート
internal enum ScriptAdapterRoute: String, CaseIterable, Sendable {
    case records
    case histories
    case results
    case weaponRecords = "weapon_records"

    /// JS側の協調的なタイムアウト。Swift側の`timeout`より先に発火させる
    var budgetMilliseconds: Int {
        self == .results ? 12_000 : 4_000
    }

    /// Swift側でエンジンを破棄するまでの時間
    var timeout: TimeInterval {
        self == .results ? 15 : 5
    }
}

/// `MAJOR.MINOR.PATCH`のみを受け付ける。プレリリースやビルドメタデータは配信しないので拒否する
internal struct SemVer: Sendable, Hashable, Comparable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int

    var description: String {
        "\(major).\(minor).\(patch)"
    }

    init?(_ value: String) {
        let parts: [Int] = value.split(separator: ".", omittingEmptySubsequences: false).compactMap { part in
            let isCanonical: Bool = part == "0" || !part.hasPrefix("0")
            guard (1 ... 9).contains(part.utf8.count), isCanonical, part.utf8.allSatisfy({ (0x30 ... 0x39).contains($0) }) else {
                return nil
            }
            return Int(part)
        }
        guard parts.count == 3 else {
            return nil
        }
        (major, minor, patch) = (parts[0], parts[1], parts[2])
        // 不正な要素は読み飛ばされるので、元の文字列と一致することを確認する
        guard description == value else {
            return nil
        }
    }

    static func < (lhs: SemVer, rhs: SemVer) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

/// 署名付きマニフェスト
internal struct ScriptAdapterManifest: Codable, Sendable, Equatable {
    static let supportedManifestVersion: Int = 1
    static let supportedSchemaVersion: Int = 1

    let manifestVersion: Int
    let keyId: String
    let publishedAt: String
    let schemaVersion: Int
    let version: String
    let minSDKVersion: String
    let scriptSHA256: String
    let scriptSize: Int
    let scriptURL: String
    let signature: String

    /// 署名対象のバイト列。`scripts/sign-adapter.mjs`と1バイトも違わないこと
    func canonicalSigningPayload() throws -> Data {
        let fields: [(name: String, value: String)] = [
            ("manifestVersion", String(manifestVersion)),
            ("keyId", keyId),
            ("publishedAt", publishedAt),
            ("schemaVersion", String(schemaVersion)),
            ("version", version),
            ("minSDKVersion", minSDKVersion),
            ("scriptSHA256", scriptSHA256),
            ("scriptSize", String(scriptSize)),
            ("scriptURL", scriptURL),
        ]
        // `\r\n`は1つの`Character`として扱われるので、必ずバイト単位で検査する
        guard fields.allSatisfy({ $0.value.utf8.allSatisfy { ![0x00, 0x0A, 0x0D].contains($0) } }) else {
            throw ScriptAdapterFault.invalidManifest
        }
        let lines = ["splatnet3-adapter-manifest-v1"] + fields.map { "\($0.name)=\($0.value)" }
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }
}

internal enum AdapterRefreshOutcome: Sendable, Equatable {
    case updated
    case upToDate
    /// 前回の確認から十分な時間が経過していない
    case throttled
    /// 無効化されている、またはセキュリティ状態を読み込めない
    case disabled
    case failed(ScriptAdapterFault)
}

/// `active-envelope.json`。マニフェストとスクリプトを1つのファイルにまとめ、片方だけが更新されないようにする
internal struct AdapterEnvelope: Codable {
    static let supportedVersion: Int = 1

    let envelopeVersion: Int
    let manifest: ScriptAdapterManifest
    let scriptBase64: String
}

/// スクリプト自身が申告するメタデータ
internal struct AdapterMetadata: Sendable, Equatable {
    private struct Payload: Decodable {
        let queryHashes: [String: String]
    }

    private static let queries: [String: SHA256Hash] = [
        "CoopRecordQuery": .CoopRecordQuery,
        "CoopHistoryQuery": .CoopHistoryQuery,
        "CoopHistoryDetailQuery": .CoopHistoryDetailQuery,
        "WeaponRecordQuery": .WeaponRecordQuery,
    ]

    let version: SemVer
    let queryHashes: [SHA256Hash: String]

    init(schemaVersion: Double, adapterVersion: String, metadataJSON: String) throws {
        guard schemaVersion == Double(ScriptAdapterManifest.supportedSchemaVersion),
              let version: SemVer = .init(adapterVersion),
              let payload: Payload = try? JSONDecoder().decode(Payload.self, from: Data(metadataJSON.utf8))
        else {
            throw ScriptAdapterFault.invalidOutput
        }
        self.version = version
        queryHashes = try payload.queryHashes.reduce(into: [:]) { result, element in
            guard let query: SHA256Hash = Self.queries[element.key], element.value.isLowercaseSHA256 else {
                throw ScriptAdapterFault.invalidOutput
            }
            result[query] = element.value
        }
    }
}

/// 検証済みのスクリプト。1回の呼び出しの間は同じ世代を使い続ける
internal struct AdapterGeneration: Sendable, Equatable {
    enum SourceKind: Sendable {
        case bundled
        case cached
    }

    let source: SourceKind
    let version: SemVer
    let sha256: String
    let scriptData: Data
    let queryHashes: [SHA256Hash: String]
}

/// SplatNet3のレスポンスからエラーの種類だけを取り出す
internal enum GraphQLErrorProbe {
    private struct Response: Decodable {
        let errors: [Failure]
    }

    private struct Failure: Decodable {
        private enum CodingKeys: String, CodingKey {
            case message
            case extensions
        }

        private struct Extensions: Decodable {
            let code: String
        }

        let isPersistedQueryNotFound: Bool

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let code: String? = try? container.decode(Extensions.self, forKey: .extensions).code
            let message: String? = try? container.decode(String.self, forKey: .message)
            isPersistedQueryNotFound = code == "PERSISTED_QUERY_NOT_FOUND"
                || message?.lowercased().contains("persistedquerynotfound") == true
        }
    }

    /// 変換前のレスポンスが`PersistedQueryNotFound`かどうか
    static func isPersistedQueryNotFound(_ data: Data) -> Bool {
        guard let response: Response = try? JSONDecoder().decode(Response.self, from: data) else {
            return false
        }
        return response.errors.contains(where: \.isPersistedQueryNotFound)
    }
}

/// アダプターの内部エラー
///
/// JSの例外文字列やSplatNet3のレスポンスには個人情報が含まれうるので、関連値として保持してはならない
internal enum ScriptAdapterFault: Error, Sendable, Equatable {
    // 変換
    case javaScriptException
    case graphQLError
    case persistedQueryNotFound
    case unknownWeapon(String)
    case deadlineExceeded
    case executorTimeout
    /// 他の呼び出しがタイムアウトし、キューごと破棄された
    case executorDetached
    case inputInvalid
    case outputTooLarge
    case invalidOutput
    case validationFailed
    /// 隔離済み、またはリモートスクリプトが無効化されている
    case generationUnavailable
    case bundledResourceUnavailable
    case storageUnavailable

    // 更新
    case transportFailed
    case payloadTooLarge
    case invalidManifest
    case invalidSignature
    case versionRejected
    case quarantined

    private static let prefix: String = "ADAPTER_ERR:"
    private static let unknownWeaponPrefix: String = "UNKNOWN_WEAPON:"

    /// 既知の`ADAPTER_ERR:*`だけを解釈し、それ以外の文字列は破棄する
    init(exceptionText: String) {
        let text: Substring = exceptionText.hasPrefix("Error: ") ? exceptionText.dropFirst(7) : exceptionText[...]
        guard text.hasPrefix(Self.prefix) else {
            self = .javaScriptException
            return
        }
        let code: Substring = text.dropFirst(Self.prefix.count)
        switch code {
        case "GRAPHQL_PERSISTED_QUERY_NOT_FOUND":
            self = .persistedQueryNotFound
        case "GRAPHQL_ERROR":
            self = .graphQLError
        case "DEADLINE_EXCEEDED":
            self = .deadlineExceeded
        case _ where code.hasPrefix(Self.unknownWeaponPrefix):
            let hash: String = .init(code.dropFirst(Self.unknownWeaponPrefix.count))
            self = .unknownWeapon(hash.isLowercaseSHA256 ? hash : "unknown_weapon")
        default:
            self = .javaScriptException
        }
    }

    /// 別の世代で再試行する価値があるかどうか
    var isRetryable: Bool {
        switch self {
        case .javaScriptException, .persistedQueryNotFound, .unknownWeapon, .deadlineExceeded, .executorTimeout, .executorDetached,
             .outputTooLarge, .invalidOutput, .validationFailed, .generationUnavailable, .storageUnavailable:
            true
        default:
            false
        }
    }

    /// 同じ入力で同梱版が成功した場合に、スクリプト自体を隔離してよいかどうか
    var isQuarantinable: Bool {
        switch self {
        case .javaScriptException, .deadlineExceeded, .executorTimeout, .outputTooLarge, .invalidOutput, .validationFailed:
            true
        default:
            false
        }
    }

    /// 公開APIから投げるエラー。固定のコード以外は含まない
    var spError: SPError {
        switch self {
        case let .unknownWeapon(hash):
            .UnsupportedHash(hash)
        case .deadlineExceeded, .executorTimeout, .executorDetached:
            .RequestTimeout
        case .inputInvalid:
            .EncodingFailed
        case .invalidSignature:
            .InvalidSignature
        case .transportFailed:
            .SessionTaskFailed
        default:
            .DecodingFailed(.dataCorrupted(.init(codingPath: [], debugDescription: code)))
        }
    }

    /// ログと`debugDescription`に出力してよい固定のコード
    var code: String {
        switch self {
        case .javaScriptException:
            "adapter_js_exception"
        case .graphQLError:
            "adapter_graphql_error"
        case .persistedQueryNotFound:
            "adapter_persisted_query_not_found"
        case .unknownWeapon:
            "adapter_unknown_weapon"
        case .deadlineExceeded, .executorTimeout, .executorDetached:
            "adapter_timeout"
        case .inputInvalid:
            "adapter_invalid_input"
        case .outputTooLarge:
            "adapter_output_too_large"
        case .invalidOutput:
            "adapter_invalid_output"
        case .validationFailed:
            "adapter_validation_failed"
        case .generationUnavailable, .bundledResourceUnavailable, .storageUnavailable:
            "adapter_unavailable"
        case .transportFailed:
            "adapter_transport_failed"
        case .payloadTooLarge:
            "adapter_payload_too_large"
        case .invalidManifest:
            "adapter_invalid_manifest"
        case .invalidSignature:
            "adapter_invalid_signature"
        case .versionRejected:
            "adapter_version_rejected"
        case .quarantined:
            "adapter_quarantined"
        }
    }

    /// 内部エラーを公開APIのエラーに変換する。`CancellationError`や`SPError`はそのまま返す
    static func publicError(from error: any Error) -> any Error {
        (error as? ScriptAdapterFault)?.spError ?? SPError.map(error, response: nil)
    }
}

public extension Firebolt {
    /// リポジトリの`VERSION`と常に一致させる
    static let sdkVersion: String = "1.0.0"
}

internal extension Firebolt {
    /// 署名鍵の失効などで、保存済みのバージョン下限をリセットする必要があるときに増やす
    static let adapterKeyEpoch: Int = 1
}

internal extension AdapterGeneration {
    init(source: SourceKind, script: Data, metadata: AdapterMetadata) {
        self.init(
            source: source,
            version: metadata.version,
            sha256: script.sha256HexString,
            scriptData: script,
            queryHashes: metadata.queryHashes
        )
    }
}

/// 関連値を持たない`String`の列挙型なので安全。自動生成されるファイルには手を加えず、ここで宣言する
extension SHA256Hash: @unchecked Sendable {}

internal extension String {
    /// 小文字16進数64文字
    var isLowercaseSHA256: Bool {
        utf8.count == 64 && utf8.allSatisfy { (0x30 ... 0x39).contains($0) || (0x61 ... 0x66).contains($0) }
    }
}

internal extension Sequence<UInt8> {
    var hexString: String {
        let digits: [Character] = .init("0123456789abcdef")
        return reduce(into: "") { result, byte in
            result.append(digits[Int(byte >> 4)])
            result.append(digits[Int(byte & 0x0F)])
        }
    }
}

internal extension Data {
    var sha256HexString: String {
        SHA256.hash(data: self).hexString
    }
}
