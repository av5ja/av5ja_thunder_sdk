//
//  Firebolt.swift
//  Firebolt
//
//  Created by tkgstrator on 2021/11/20.
//  Copyright © 2021 Magi, Corporation. All rights reserved.
//

import Alamofire
import Foundation
import Mudmouth
import QuantumLeapLogging
import UserNotifications

/// SplatNet3とSalmon Statsのクライアント
///
/// `@unchecked Sendable`: 格納プロパティは全て`let`か、`credentialLock`で保護された`authentication`と`_adapterEngine`のみ
open class Firebolt: Session, @unchecked Sendable {
    /// 認証情報の保存先と、セッション内で共有するインターセプター
    private struct Authentication {
        let store: any CredentialStore
        let interceptor: AuthenticationInterceptor<CredentialAuthenticator>

        init(store: any CredentialStore) {
            self.store = store
            interceptor = .init(authenticator: CredentialAuthenticator(store: store))
        }
    }

    /// SplatNet3への最大同時リクエスト数
    internal static let maxConcurrentRequests: Int = 6

    internal let encoder: JSONEncoder = .init()
    internal let decoder: JSONDecoder = .init(dateDecodingStrategy: .atom)
    private let credentialLock: NSLock = .init()
    private var authentication: Authentication = .init(store: KeychainCredentialStore())
    /// 指定イニシャライザを追加すると`Session`のイニシャライザが継承されないので、初期値を持たせる
    private var _adapterEngine: ScriptAdapterEngine = .shared

    internal convenience init(configuration: URLSessionConfiguration, store: any CredentialStore) {
        self.init(configuration: configuration)
        credentialLock.withLock { authentication = .init(store: store) }
    }

    internal convenience init(configuration: URLSessionConfiguration, store: any CredentialStore, adapterEngine: ScriptAdapterEngine) {
        self.init(configuration: configuration, store: store)
        credentialLock.withLock { _adapterEngine = adapterEngine }
    }

    private var adapterEngine: ScriptAdapterEngine {
        credentialLock.withLock { _adapterEngine }
    }

    /// 保存されている認証情報を反映した共有インターセプターを返す
    ///
    /// 認証情報を設定するとインターセプターの更新状態がリセットされるので、変化があったときだけ設定する
    internal func authenticationInterceptor() throws -> AuthenticationInterceptor<CredentialAuthenticator> {
        try credentialLock.withLock {
            let interceptor = authentication.interceptor
            let current: UserInfo? = interceptor.credential
            let stored: UserInfo? = try authentication.store.load()
            if current?.bulletToken.token != stored?.bulletToken.token
                || current?.gameWebToken.rawValue != stored?.gameWebToken.rawValue
                || current?.version != stored?.version
                || current?.userAgent != stored?.userAgent
                || current?.requiresRefresh != stored?.requiresRefresh {
                interceptor.credential = stored
            }
            return interceptor
        }
    }

    /// HTMLなどのJSONではないレスポンスを拒否する
    private static func validateJSON(response: HTTPURLResponse, data: Data?) -> Result<Void, any Error> {
        if let mimeType: String = response.mimeType?.lowercased(), mimeType != "application/json", !mimeType.hasSuffix("+json") {
            return .failure(SPError.ResponseValidationFailed)
        }
        let first: UInt8? = data?.first(where: { ![0x20, 0x09, 0x0A, 0x0D].contains($0) })
        return first == UInt8(ascii: "<") ? .failure(SPError.ResponseValidationFailed) : .success(())
    }

    /// ステータスコードとレスポンスの形式を検証してからレスポンスを返す
    private func send(_ request: any URLRequestConvertible, interceptor: (any RequestInterceptor)? = nil) async throws -> Data {
        try Task.checkCancellation()
        let response = await self.request(request, interceptor: interceptor)
            // リダイレクト先のHTMLを受け取らないように、リダイレクトはエラーにする
            .redirect(using: Redirector.doNotFollow)
            .validate(statusCode: 200 ..< 300)
            .validate { _, response, data in Self.validateJSON(response: response, data: data) }
            .onURLRequestCreation(perform: { request in
                // ヘッダーには認証情報が含まれるのでメソッドとパスだけを出力する
                Logger.debug("\(request.httpMethod ?? "") \(request.url?.path ?? "")")
            })
            .serializingData(automaticallyCancelling: true)
            .response
        switch response.result {
        case let .success(data):
            return data
        case let .failure(error):
            let mapped: any Error = SPError.map(error, response: response.response)
            if !(mapped is CancellationError) {
                Logger.error(Self.failureMessage(for: mapped, request: response.request, response: response.response))
            }
            throw mapped
        }
    }

    /// 失敗したリクエストのログを作成する
    ///
    /// ヘッダーやクエリには認証情報が含まれうるので、メソッドとホストとパスとステータスコードだけを含める。
    /// `SPError`以外のエラーの説明には認証情報やURLが含まれうるので、型名だけを含める
    internal static func failureMessage(for error: any Error, request: URLRequest?, response: HTTPURLResponse?) -> String {
        let url: URL? = request?.url ?? response?.url
        let target = "\(url?.host ?? "")\(url?.path ?? "")"
        let summary: String = (error as? SPError).map { $0.errorDescription ?? $0.title } ?? String(describing: type(of: error))
        // `SPError.StatusCode`の説明にはステータスコードが含まれるので、重複させない
        let status: String? = response.map { "HTTP \($0.statusCode)" }.flatMap { summary.contains($0) ? nil : $0 }
        return [request?.httpMethod, target, status, summary]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw SPError.map(error, response: nil)
        }
    }

    /// SplatNet3
    /// - Parameter hashOverride: アダプターが指定するPersisted Queryのハッシュ
    internal func fetch(_ request: some RequestType, hashOverride: String? = nil) async throws -> Data {
        let convertible: any URLRequestConvertible
        do {
            convertible = try hashOverride.map { try request.asURLRequest(hashOverride: $0) } ?? request
        } catch {
            throw SPError.map(error, response: nil)
        }
        return try await send(convertible, interceptor: authenticationInterceptor())
    }

    /// SplatNet3から取得したレスポンスを端末上で変換する
    internal func dispatch<T: DispatchType>(_ request: T) async throws -> T.ResponseType {
        let engine: ScriptAdapterEngine = adapterEngine
        do {
            var attempts: AdapterAttempts = try await .init(engine: engine)
            let data: Data = try await fetch(request, hashOverride: attempts.queryHash(for: request.hash))
            let response: T.ResponseType = try await attempts.transform(
                data,
                route: request.adapterRoute,
                query: request.hash,
                refetch: { try await fetch(request, hashOverride: $0) },
                decode: { try Self.decodeAdapterOutput(T.ResponseType.self, from: $0) }
            )
            Task { await engine.refreshIfNeeded() }
            return response
        } catch {
            throw ScriptAdapterFault.publicError(from: error)
        }
    }

    private static func decodeAdapterOutput<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let response: T = try ScriptAdapterOutputValidator.decode(type, from: data)
        switch response {
        case let records as CoopRecordQuery.Response:
            try ScriptAdapterOutputValidator.validate(records: records)
        case let histories as CoopHistoryQuery.Response:
            try ScriptAdapterOutputValidator.validate(histories: histories)
        default:
            break
        }
        return response
    }

    /// 全てのリザルトを取得する前に1件だけ取得して、ハッシュが有効なことを確認する
    private func probeCoopHistoryDetail(resultId: CoopHistoryDetail.Id, attempts: inout AdapterAttempts) async throws -> Data {
        let query: CoopHistoryDetailQuery = .init(resultId: resultId)
        while true {
            try Task.checkCancellation()
            let hash: String = attempts.queryHash(for: query.hash)
            let data: Data = try await fetch(query, hashOverride: hash)
            guard GraphQLErrorProbe.isPersistedQueryNotFound(data) else {
                return data
            }
            guard try await attempts.advance(after: .persistedQueryNotFound, query: query.hash, fetchedHash: hash) else {
                throw ScriptAdapterFault.persistedQueryNotFound
            }
        }
    }

    private func fetchCoopHistoryDetails(resultIds: some Sequence<CoopHistoryDetail.Id>, hash: String) async throws -> [Data] {
        try await resultIds.concurrentMap(maxConcurrentTasks: Self.maxConcurrentRequests) { [self] resultId in
            try await fetch(CoopHistoryDetailQuery(resultId: resultId), hashOverride: hash)
        }
    }

    private static func resultsPayload(
        histories: [CoopHistoryQuery.CoopHistory],
        resultIds: [[CoopHistoryDetail.Id]],
        details: [Data]
    ) throws -> Data {
        var remaining: ArraySlice<Data> = details[...]
        let parameters: [CoopResultQuery.CoopHistory<Data>] = zip(histories, resultIds).map { history, resultIds in
            defer { remaining = remaining.dropFirst(resultIds.count) }
            return CoopResultQuery.CoopHistory(schedule: history.schedule, results: Array(remaining.prefix(resultIds.count)))
        }
        return try CoopResultQuery(histories: parameters).encodeLocalPayload()
    }

    /// サーモンランのステージ別・オオモノ別の累計記録を取得する
    /// - Returns: ステージ記録とオオモノ撃破記録を含むレスポンス
    open func getCoopRecord() async throws -> CoopRecordQuery.Response {
        try await dispatch(CoopRecordQuery())
    }

    /// ブキのきろくを取得する
    /// - Returns: ブキ記録のレスポンス
    open func getWeaponRecord() async throws -> WeaponRecordQuery.Response {
        try await dispatch(WeaponRecordQuery())
    }

    /// サーモンランのリザルト履歴一覧を取得する
    /// - Returns: スケジュールごとのリザルトID一覧を含むレスポンス
    open func getCoopHistory() async throws -> CoopHistoryQuery.Response {
        try await dispatch(CoopHistoryQuery())
    }

    /// 指定したリザルトIDのサーモンラン詳細データをSplatNet3から取得する
    /// - Parameter resultId: 取得対象のリザルトID
    /// - Returns: SplatNet3から返されたリザルト詳細のJSONデータ
    open func getCoopHistoryDetail(resultId: CoopHistoryDetail.Id) async throws -> Data {
        let query: CoopHistoryDetailQuery = .init(resultId: resultId)
        // アダプターを利用できない場合は、SDKに組み込まれたハッシュで取得する
        let hash: String? = try? await adapterEngine.currentGeneration().queryHashes[query.hash]
        return try await fetch(query, hashOverride: hash)
    }

    /// サーモンランのスケジュール一覧を取得する
    /// - Returns: スケジュール一覧を含むレスポンス
    open func getCoopSchedules() async throws -> CoopScheduleQuery.Response {
        try await decode(CoopScheduleQuery.Response.self, from: send(CoopScheduleQuery()))
    }

    /// 指定した日時より後のサーモンランのリザルトをまとめて取得する
    /// - Parameter lastPlayedTime: この日時より後にプレイしたリザルトを取得する
    /// - Returns: スケジュールごとのリザルト詳細
    open func getCoopResults(lastPlayedTime: Date = .init(timeIntervalSince1970: 0)) async throws -> CoopResultQuery.Response<CoopHistoryDetailQuery.Response> {
        let engine: ScriptAdapterEngine = adapterEngine
        do {
            var attempts: AdapterAttempts = try await .init(engine: engine)
            let histories: [CoopHistoryQuery.CoopHistory] = try await getCoopHistory().histories
            // 同時リクエスト数を全体で制限するため、スケジュールごとではなく全てのリザルトをまとめて取得する
            let resultIds: [[CoopHistoryDetail.Id]] = histories.map { $0.results.filter { $0.playTime > lastPlayedTime } }
            let allIds: [CoopHistoryDetail.Id] = resultIds.flatMap { $0 }
            var details: [Data] = []
            if let firstId: CoopHistoryDetail.Id = allIds.first {
                details = try await [probeCoopHistoryDetail(resultId: firstId, attempts: &attempts)]
            }
            let query: SHA256Hash = .CoopHistoryDetailQuery
            details += try await fetchCoopHistoryDetails(resultIds: allIds.dropFirst(), hash: attempts.queryHash(for: query))
            let response: CoopResultQuery.Response<CoopHistoryDetailQuery.Response> = try await attempts.transform(
                Self.resultsPayload(histories: histories, resultIds: resultIds, details: details),
                route: .results,
                query: query,
                refetch: { hash in
                    let details: [Data] = try await fetchCoopHistoryDetails(resultIds: allIds, hash: hash)
                    return try Self.resultsPayload(histories: histories, resultIds: resultIds, details: details)
                },
                decode: { data in
                    let response = try ScriptAdapterOutputValidator.decode(ScriptAdapterOutputValidator.ResultsResponse.self, from: data)
                    try ScriptAdapterOutputValidator.validate(results: response, expectedSchedules: histories.map(\.schedule), expectedIds: resultIds)
                    return response
                }
            )
            Task { await engine.refreshIfNeeded() }
            return response
        } catch {
            throw ScriptAdapterFault.publicError(from: error)
        }
    }

    /// 通知に含まれる認証情報をKeychainに保存する
    /// - Returns: 必要な認証情報が含まれていなければ`false`
    /// - Throws: トークンの形式が不正な場合やKeychainへの書き込みに失敗した場合
    public static func configure(response: UNNotificationResponse) throws -> Bool {
        try configure(
            bulletToken: response.bulletToken,
            gameWebToken: response.gameWebToken,
            version: response.version,
            userAgent: response.userAgent,
            store: KeychainCredentialStore()
        )
    }

    internal static func configure(
        bulletToken: String?,
        gameWebToken: String?,
        version: String?,
        userAgent: String?,
        store: any CredentialStore
    ) throws -> Bool {
        guard let bulletToken, let gameWebToken, let version, let userAgent else {
            return false
        }
        try store.save(UserInfo(bulletToken: bulletToken, gameWebToken: gameWebToken, version: version, userAgent: userAgent))
        return true
    }

    /// Keychainに保存されている認証情報を削除する
    ///
    /// 保存されていない場合は何もしない。既に送信されたリクエストはキャンセルしないので、
    /// `Firebolt`のインスタンスを保持している場合は`signOut()`を利用する
    ///
    /// シミュレータでは環境変数の認証情報が利用されるので、削除後もサインアウト状態にはならない
    /// - Throws: Keychainからの削除に失敗した場合
    public static func clearStoredCredentials() throws {
        try KeychainCredentialStore().clear()
    }

    /// 実行中のリクエストを全てキャンセルし、メモリ上と保存先の認証情報を削除する
    ///
    /// キャンセルは非同期に行われ、実行中だった呼び出しには`CancellationError`が投げられる
    ///
    /// シミュレータでは環境変数の認証情報が利用されるので、削除後もサインアウト状態にはならない
    /// - Throws: 保存先からの削除に失敗した場合。リクエストはキャンセルされるが認証情報は残っているので、再度呼び出す必要がある
    public func signOut() throws {
        cancelAllRequests()
        try credentialLock.withLock {
            // キャンセルが間に合わなかったリクエストに認証情報が付与されないように、保存先より先に破棄する
            authentication.interceptor.credential = nil
            try authentication.store.clear()
        }
    }
}
