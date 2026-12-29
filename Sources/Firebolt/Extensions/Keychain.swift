//
//  Keychain.swift
//  Firebolt
//
//  Created by tkgstrator on 2021/11/20.
//  Copyright © 2021 Magi, Corporation. All rights reserved.
//

import Foundation
import QuantumLeapKeychain

extension SecureKeychain {
    /// Fireboltの認証情報保存に利用する既定のKeychain設定
    ///
    /// 従来の`KeychainAccess.Keychain()`と同じサービス名・アクセシビリティを維持し、
    /// 既存の保存済み認証情報をそのまま読み書きできるようにする
    internal static var firebolt: SecureKeychain {
        .init(
            service: Bundle.main.bundleIdentifier ?? "Firebolt",
            accessibility: .afterFirstUnlock
        )
    }
}
