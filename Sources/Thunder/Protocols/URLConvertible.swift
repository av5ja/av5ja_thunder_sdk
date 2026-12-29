//
//  URLConvertible.swift
//  Thunder
//
//  Created by tkgstrator on 2024/05/05.
//  Copyright © 2024 Magi, Corporation. All rights reserved.
//
//  Generated automatically by SplatNet3Gen, do not edit.
//

import Foundation

public protocol URLConvertible: UndefinedRawRepresentable {
    var path: String { get }
    var assetURL: URL? { get }
}

extension URLConvertible where RawValue == String {
    public var assetURL: URL? {
        // `isDirectory`を明示しないと生成のたびにファイルシステムへ問い合わせが発生する
        AssetCache.directory
            .appendingPathComponent(path, isDirectory: true)
            .appendingPathComponent(rawValue, isDirectory: false)
            .appendingPathExtension("png")
    }
}
