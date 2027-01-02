//
//  CredentialAuthenticator.swift
//  Firebolt
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import Alamofire
import Foundation
import Mudmouth

/// SplatNet3へのリクエストに認証情報を付与する
///
/// `Firebolt`自身を`AuthenticationInterceptor`に渡して保持すると循環参照になるため、独立したクラスにしている
internal final class CredentialAuthenticator: Authenticator {
    private let store: any CredentialStore

    init(store: any CredentialStore) {
        self.store = store
    }

    func apply(_ credential: UserInfo, to urlRequest: inout URLRequest) {
        urlRequest.headers.update(.authorization(bearerToken: credential.bulletToken.token))
        urlRequest.headers.update(.userAgent(credential.userAgent))
        urlRequest.headers.update(name: "X-Web-View-Ver", value: credential.version)
    }

    /// トークンの再取得にはVPNを利用したログインが必要なので、ここでは保存済みの新しい認証情報があるかだけを確認する
    ///
    /// `completion`は成功・失敗に関わらず必ず一度だけ呼ばれる
    func refresh(_ credential: UserInfo, for session: Session, completion: @escaping @Sendable (Result<UserInfo, any Error>) -> Void) {
        completion(Result(catching: {
            guard let stored: UserInfo = try store.load(),
                  !stored.requiresRefresh,
                  credential.requiresRefresh || stored.bulletToken.token != credential.bulletToken.token
            else {
                throw SPError.Unauthorized
            }
            return stored
        }))
    }

    func didRequest(_ urlRequest: URLRequest, with response: HTTPURLResponse, failDueToAuthenticationError error: any Error) -> Bool {
        SPError.isAuthenticationStatus(response.statusCode, for: response.url ?? urlRequest.url)
    }

    func isRequest(_ urlRequest: URLRequest, authenticatedWith credential: UserInfo) -> Bool {
        urlRequest.headers["Authorization"] == HTTPHeader.authorization(bearerToken: credential.bulletToken.token).value
    }
}
