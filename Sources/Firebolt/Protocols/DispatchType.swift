//
//  DispatchType.swift
//  Firebolt
//
//  Created by tkgstrator on 2021/07/03.
//  Copyright © 2021 Magi, Corporation. All rights reserved.
//

import Alamofire
import Foundation
import Thunder

/// 1回の呼び出しで利用するアダプターの世代を管理する
///
/// 失敗した場合は、開始時の世代、より新しいリモート版、同梱版の順に、同じスクリプトは1回だけ試す
internal struct AdapterAttempts {
    private static let maximumCount: Int = 3

    private let engine: ScriptAdapterEngine
    /// 現在利用している世代
    private(set) var generation: AdapterGeneration
    private var triedSHAs: Set<String>
    /// 同梱版が成功した場合に隔離するリモート版
    private var suspects: [AdapterGeneration] = []

    init(engine: ScriptAdapterEngine) async throws {
        self.engine = engine
        generation = try await engine.currentGeneration()
        triedSHAs = [generation.sha256]
    }

    /// 現在の世代でSplatNet3に送信するPersisted Queryのハッシュ
    func queryHash(for query: SHA256Hash) -> String {
        Self.queryHash(for: query, in: generation)
    }

    /// 取得済みのレスポンスを変換する。失敗した場合は世代を切り替えて再試行する
    /// - Parameters:
    ///   - payload: 現在の世代のハッシュで取得したレスポンス
    ///   - refetch: `PersistedQueryNotFound`でハッシュが変わった場合に、新しいハッシュで取得し直す
    ///   - decode: 変換結果をデコードして検証する
    mutating func transform<Output>(
        _ payload: Data,
        route: ScriptAdapterRoute,
        query: SHA256Hash,
        refetch: (String) async throws -> Data,
        decode: (Data) throws -> Output
    ) async throws -> Output {
        var payload: Data = payload
        var fetchedHash: String = queryHash(for: query)
        while true {
            do {
                // `results`は複数のレスポンスをまとめたものなので、取得時に1件目を検査している
                if route != .results, GraphQLErrorProbe.isPersistedQueryNotFound(payload) {
                    throw ScriptAdapterFault.persistedQueryNotFound
                }
                let output: Output = try await decode(engine.transform(route: route, rawData: payload, generation: generation))
                await quarantineSuspects()
                return output
            } catch let fault as ScriptAdapterFault {
                guard try await advance(after: fault, query: query, fetchedHash: fetchedHash) else {
                    throw fault
                }
                if fault == .persistedQueryNotFound {
                    fetchedHash = queryHash(for: query)
                    payload = try await refetch(fetchedHash)
                }
            }
        }
    }

    /// 次に試す世代に切り替える
    /// - Returns: 試せる世代が残っていない場合は`false`
    mutating func advance(after fault: ScriptAdapterFault, query: SHA256Hash, fetchedHash: String) async throws -> Bool {
        guard fault.isRetryable, triedSHAs.count < Self.maximumCount else {
            return false
        }
        try Task.checkCancellation()
        if generation.source == .cached, fault.isQuarantinable {
            suspects.append(generation)
        }
        // ハッシュが同じ世代で取得し直しても、`PersistedQueryNotFound`は解消しない
        let rejectedHash: String? = fault == .persistedQueryNotFound ? fetchedHash : nil
        let tried: Set<String> = triedSHAs
        let isUsable: (AdapterGeneration) -> Bool = {
            !tried.contains($0.sha256) && Self.queryHash(for: query, in: $0) != rejectedHash
        }
        var next: AdapterGeneration?
        if triedSHAs.count == 1 {
            var latest: AdapterGeneration = try await engine.currentGeneration()
            // 他の呼び出しが更新していなければ、更新を確認する
            if !isUsable(latest) {
                await engine.forceRefreshIfAllowed()
                latest = try await engine.currentGeneration()
            }
            next = isUsable(latest) ? latest : nil
        }
        if next == nil, generation.source == .cached {
            let bundled: AdapterGeneration = try await engine.bundledGeneration()
            next = isUsable(bundled) ? bundled : nil
        }
        guard let next else {
            return false
        }
        generation = next
        triedSHAs.insert(next.sha256)
        return true
    }

    private func quarantineSuspects() async {
        guard generation.source == .bundled else {
            return
        }
        for suspect in suspects {
            await engine.quarantine(suspect)
        }
    }

    private static func queryHash(for query: SHA256Hash, in generation: AdapterGeneration) -> String {
        generation.queryHashes[query] ?? query.rawValue
    }
}

public protocol DispatchType: RequestType {
    /// バージョン
    var version: Int { get }
    /// パス
    var targetPath: String { get }
    /// Salmon StatsのURL
    var targetURL: URL { get }

    @available(*, deprecated, message: "Local JS adapter is now used")
    func asURLRequest(data: Data) throws -> URLRequest
}

public extension DispatchType {
    var targetURL: URL {
        ThunderEndpoint.apiBaseURL
    }

    var targetPath: String {
        switch hash {
        case .CoopHistoryQuery:
            "v\(version)/histories"
        case .CoopHistoryDetailQuery:
            "v\(version)/results"
        case .CoopRecordQuery:
            "v\(version)/records"
        case .WeaponRecordQuery:
            "v\(version)/weapon_records"
        default:
            fatalError("This Query Is Not Implemented")
        }
    }

    @available(*, deprecated, message: "Local JS adapter is now used")
    func asURLRequest(data: Data) throws -> URLRequest {
        var request: URLRequest = .init(url: targetURL.appendingPathComponent(targetPath))
        request.method = HTTPMethod.post
        request.timeoutInterval = TimeInterval(10)
        request.allHTTPHeaderFields = headers?.dictionary
        request.headers.add(.userAgent("av5ja/\(Thunder.bundleShortVersion)"))
        // SplatNet3のレスポンスは加工せずにそのまま転送する
        request.headers.update(.contentType("application/json"))
        request.httpBody = data
        return request
    }
}

internal extension DispatchType {
    /// SplatNet3のレスポンスを変換するアダプターのルート
    var adapterRoute: ScriptAdapterRoute {
        switch hash {
        case .CoopHistoryQuery:
            .histories
        case .CoopHistoryDetailQuery:
            .results
        case .CoopRecordQuery:
            .records
        case .WeaponRecordQuery:
            .weaponRecords
        default:
            fatalError("This Query Is Not Implemented")
        }
    }
}
