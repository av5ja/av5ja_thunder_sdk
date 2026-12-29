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
/// `@unchecked Sendable`: 格納プロパティは全て`let`か、`credentialLock`で保護された`authentication`のみ
open class Firebolt: Session, @unchecked Sendable {
    /// 認証情報の保存先と、セッション内で共有するインターセプター
    private struct Authentication {
        let store: any CredentialStore
        let interceptor: AuthenticationInterceptor<CredentialAuthenticator>

        init(store: any CredentialStore) {
            self.store = store
            self.interceptor = .init(authenticator: CredentialAuthenticator(store: store))
        }
    }

    /// SplatNet3への最大同時リクエスト数
    internal static let maxConcurrentRequests: Int = 6

    internal let encoder: JSONEncoder = .init()
    internal let decoder: JSONDecoder = .init(dateDecodingStrategy: .atom)
    private let credentialLock: NSLock = .init()
    private var authentication: Authentication = .init(store: KeychainCredentialStore())

    internal convenience init(configuration: URLSessionConfiguration, store: any CredentialStore) {
        self.init(configuration: configuration)
        credentialLock.withLock({ authentication = .init(store: store) })
    }

    /// 保存されている認証情報を反映した共有インターセプターを返す
    ///
    /// 認証情報を設定するとインターセプターの更新状態がリセットされるので、変化があったときだけ設定する
    internal func authenticationInterceptor() throws -> AuthenticationInterceptor<CredentialAuthenticator> {
        try credentialLock.withLock({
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
        })
    }

    /// ステータスコードを検証してからレスポンスを返す
    private func send(_ request: any URLRequestConvertible, interceptor: (any RequestInterceptor)? = nil) async throws -> Data {
        try Task.checkCancellation()
        let response = await self.request(request, interceptor: interceptor)
            .validate(statusCode: 200..<300)
            .onURLRequestCreation(perform: { request in
                // ヘッダーには認証情報が含まれるのでメソッドとパスだけを出力する
                Logger.debug("\(request.httpMethod ?? "") \(request.url?.path ?? "")")
            })
            .serializingData(automaticallyCancelling: true)
            .response
        switch response.result {
        case .success(let data):
            return data
        case .failure(let error):
            throw SPError.map(error, response: response.response)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw SPError.map(error, response: nil)
        }
    }

    /// SplatNet3
    internal func fetch<T: RequestType>(_ request: T) async throws -> Data {
        try await send(request, interceptor: authenticationInterceptor())
    }
   
    /// Cloudflare Workers
    internal func dispatch<T: DispatchType>(_ request: T) async throws -> T.ResponseType {
        let data: Data = try await fetch(request)
        return try decode(T.ResponseType.self, from: await send(request.asURLRequest(data: data)))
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
        try await fetch(CoopHistoryDetailQuery(resultId: resultId))
    }
    
    /// サーモンランのスケジュール一覧を取得する
    /// - Returns: スケジュール一覧を含むレスポンス
    open func getCoopSchedules() async throws -> CoopScheduleQuery.Response {
        try decode(CoopScheduleQuery.Response.self, from: await send(CoopScheduleQuery()))
    }
    
    open func getCoopResults(lastPlayedTime: Date = .init(timeIntervalSince1970: 0)) async throws -> CoopResultQuery.Response<CoopHistoryDetailQuery.Response> {
        let histories: [CoopHistoryQuery.CoopHistory] = try await getCoopHistory().histories
        // 同時リクエスト数を全体で制限するため、スケジュールごとではなく全てのリザルトをまとめて取得する
        let resultIds: [[CoopHistoryDetail.Id]] = histories.map({ $0.results.filter({ $0.playTime > lastPlayedTime }) })
        let details: [Data] = try await resultIds
            .flatMap({ $0 })
            .concurrentMap(maxConcurrentTasks: Self.maxConcurrentRequests, { [self] resultId in
                try await getCoopHistoryDetail(resultId: resultId)
            })
        var remaining: ArraySlice<Data> = details[...]
        let parameters: [CoopResultQuery.CoopHistory<Data>] = zip(histories, resultIds).map({ history, resultIds in
            defer { remaining = remaining.dropFirst(resultIds.count) }
            return CoopResultQuery.CoopHistory(schedule: history.schedule, results: Array(remaining.prefix(resultIds.count)))
        })
        let data: Data = try await send(CoopResultQuery(histories: parameters))
        return try decode(CoopResultQuery.Response<CoopHistoryDetailQuery.Response>.self, from: data)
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
        try credentialLock.withLock({
            // キャンセルが間に合わなかったリクエストに認証情報が付与されないように、保存先より先に破棄する
            authentication.interceptor.credential = nil
            try authentication.store.clear()
        })
    }
}
