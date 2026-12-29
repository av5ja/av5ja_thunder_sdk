//
//  StaticMedia.swift
//  Raccoon
//
//  Created by tkgstrator on 2023/12/30
//  Copyright © 2023 Magi Corporation. All rights reserved.
//

import Foundation
import Thunder

public protocol StaticMedia: RawRepresentable, CaseIterable, Identifiable where RawValue == String {
    static var baseURL: URL { get }
    var path: String { get }
}

public extension StaticMedia {
    var id: RawValue { rawValue }
    
    /// ローカル読み込み用のURL
    static var baseURL: URL {
        AssetCache.directory
    }
   
    /// ローカル読み込み用のURL
    var path: String {
        "static/media"
    }
   
    /// ローカル読み込み用のURL
    var assetURL: URL {
        Self.baseURL
            .appendingPathComponent(path, isDirectory: true)
            .appendingPathComponent(rawValue, isDirectory: false)
    }
    
    init?(rawValue: String) {
        guard let value = Self.allCases.first(where: { $0.rawValue == rawValue }) else {
            return nil
        }
        self = value
    }
}
