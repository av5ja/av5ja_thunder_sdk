//
//  MudmouthL10n.swift
//  MudmouthCore
//
//  Created by tkgstrator on 2026/12/30.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import Foundation

public enum MudmouthL10n {
    public static func string(_ key: String) -> String {
        NSLocalizedString(key, tableName: "Localizable", bundle: .module, comment: "")
    }

    internal static func localizedString(_ key: String, localeIdentifier: String) -> String {
        guard let path = Bundle.module.path(forResource: localeIdentifier, ofType: "lproj"),
              let bundle = Bundle(path: path)
        else {
            return NSLocalizedString(key, tableName: "Localizable", bundle: .module, comment: "")
        }
        return bundle.localizedString(forKey: key, value: nil, table: "Localizable")
    }
}
