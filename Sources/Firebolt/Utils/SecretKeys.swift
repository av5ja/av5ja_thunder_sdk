//
//  SecretKeys.swift
//  ThunderApp
//  
//  Created by tkgstrator on 2024/06/15.
//  Copyright © 2024 Magi. All rights reserved.
//

import Foundation

/// シミュレータ・開発時に環境変数から読み込む認証情報
///
/// 未設定の場合は空文字列を返し、クラッシュはしない
public enum SecretKeys {
    static let gameWebToken: String = value(forKey: "THUNDER_GAME_WEB_TOKEN")
    static let bulletToken: String = value(forKey: "THUNDER_BULLET_TOKEN")
    static let xWebViewVer: String = value(forKey: "THUNDER_X_WEB_VIEW_VER")
    static let userAgent: String = value(forKey: "THUNDER_USER_AGENT")

    static func value(forKey key: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        environment[key] ?? ""
    }
}
