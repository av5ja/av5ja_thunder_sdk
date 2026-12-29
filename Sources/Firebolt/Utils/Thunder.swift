//
//  Thunder.swift
//  Firebolt
//
//  Created by tkgstrator on 2021/07/03.
//  Copyright © 2021 Magi, Corporation. All rights reserved.
//

import Foundation

public enum Thunder {
    static let bundleShortVersion: String = infoValue(forKey: "CFBundleShortVersionString")
    static let bundleVersion: String = infoValue(forKey: "CFBundleVersion")

    /// Info.plistを持たない実行環境(テストやCLI)でもクラッシュしないようにする
    private static func infoValue(forKey key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "0"
    }
}
