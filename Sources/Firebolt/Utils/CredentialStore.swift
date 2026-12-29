//
//  CredentialStore.swift
//  Firebolt
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import Foundation

/// 認証情報の保存先
internal protocol CredentialStore: Sendable {
    /// 保存されていないか、壊れていて再ログインが必要な場合は`nil`を返す。読み込み自体に失敗した場合はエラーを投げる
    func load() throws -> UserInfo?
    func save(_ credential: UserInfo) throws
}
