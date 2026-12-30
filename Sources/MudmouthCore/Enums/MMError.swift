//
//  MMError.swift
//  MudmouthCore
//
//  Created by tkgstrator on 2024/06/12.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
//

import Foundation

public enum MMError: Error, LocalizedError {
    /// 通知が許可されていない
    case NotGranted
    /// VPNの設定が見つからない
    case NotFound
    /// 証明書を配信するサーバーを起動できない
    case ServerUnavailable

    public var errorDescription: String? {
        switch self {
        case .NotGranted:
            MudmouthL10n.string("mudmouth.error.permission_denied")
        case .NotFound:
            MudmouthL10n.string("mudmouth.error.not_found")
        case .ServerUnavailable:
            MudmouthL10n.string("mudmouth.error.server_unavailable")
        }
    }
}
