//
//  AssetCache.swift
//  Thunder
//
//  Copyright © 2024 Magi, Corporation. All rights reserved.
//

import Foundation

/// ダウンロードしたアセットの保存先
///
/// アセットは再取得可能なので、バックアップ対象の書類フォルダではなくキャッシュフォルダに保存する
public enum AssetCache {
    /// 旧バージョンが書類フォルダに保存していたパス
    static let legacyPaths: [String] = [
        "static/media",
        "images/bundled",
        "fonts/bundled",
        "resources/prod",
    ]

    /// 保存先のルートフォルダ
    ///
    /// 初回アクセス時にフォルダを作成し、旧バージョンのアセットを引き継ぐ(リネームのみ)
    public static let directory: URL = {
        let manager: FileManager = .default
        let caches: URL = manager.urls(for: .cachesDirectory, in: .userDomainMask).first ?? manager.temporaryDirectory
        let directory: URL = prepare(caches.appendingPathComponent("ThunderSDK", isDirectory: true))
        // macOSの書類フォルダはアプリ専用とは限らないので触らない
        #if !os(macOS) && !targetEnvironment(macCatalyst)
        if let documents: URL = manager.urls(for: .documentDirectory, in: .userDomainMask).first {
            migrate(from: documents, to: directory)
        }
        #endif
        return directory
    }()

    /// フォルダを作成し、バックアップの対象から除外する
    static func prepare(_ directory: URL) -> URL {
        var directory: URL = directory
        var values: URLResourceValues = .init()
        values.isExcludedFromBackup = true
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? directory.setResourceValues(values)
        return directory
    }

    /// 旧バージョンのアセットを移動する
    ///
    /// 失敗しても再取得できるのでエラーは無視する
    static func migrate(from legacy: URL, to directory: URL) {
        let manager: FileManager = .default
        for path in legacyPaths {
            let source: URL = legacy.appendingPathComponent(path, isDirectory: true)
            let destination: URL = directory.appendingPathComponent(path, isDirectory: true)
            guard manager.fileExists(atPath: source.path),
                  !manager.fileExists(atPath: destination.path)
            else {
                continue
            }
            try? manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? manager.moveItem(at: source, to: destination)
            // 空でなければ失敗するので、他のファイルが残っているフォルダは削除されない
            rmdir(source.deletingLastPathComponent().path)
        }
    }
}
