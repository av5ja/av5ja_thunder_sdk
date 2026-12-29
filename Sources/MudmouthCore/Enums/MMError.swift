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
            return "Notification permission is not granted"
        case .NotFound:
            return "VPN configuration is not found"
        case .ServerUnavailable:
            return "Certificate server is unavailable"
        }
    }
}
