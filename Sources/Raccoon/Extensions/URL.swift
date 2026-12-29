//
//  URL.swift
//  Raccoon
//
//  Created by tkgstrator on 2023/12/30
//  Copyright © 2023 Magi Corporation. All rights reserved.
//

import Foundation

extension URL {
    /// アセットを保存するときの、保存先フォルダからの相対パス
    ///
    /// ファイル名に含まれるハッシュ値は取り除く(`name.hash.png` -> `name.png`)
    /// 空の要素や`..`を含むなど、保存先フォルダの外に出る可能性があるURLでは`nil`を返す
    var assetPath: String? {
        guard let encodedPath: String = URLComponents(url: self, resolvingAgainstBaseURL: true)?.percentEncodedPath,
              encodedPath.hasPrefix("/")
        else {
            return nil
        }
        // 分割してからデコードすることで、`%2F`や`%2E%2E`によるすり抜けを防ぐ
        let segments: [String] = encodedPath.dropFirst()
            .split(separator: "/", omittingEmptySubsequences: false)
            .compactMap({ String($0).removingPercentEncoding })
            .filter({ $0.isSafePathSegment })
        guard segments.count == encodedPath.filter({ $0 == "/" }).count,
              let fileName: String = segments.last?.assetFileName
        else {
            return nil
        }
        return (segments.dropLast() + [fileName]).joined(separator: "/")
    }
    
    /// アセットの保存先
    /// - Parameter directory: 保存先のルートフォルダ
    /// - Returns: 安全な保存先が決められない場合は`nil`
    func assetFileURL(in directory: URL) -> URL? {
        assetPath.map({ directory.appendingPathComponent($0, isDirectory: false) })
    }
}

private extension String {
    var isSafePathSegment: Bool {
        !isEmpty && self != "." && self != ".." && !contains("/") && !contains("\0")
    }
    
    /// ハッシュ値を取り除いたファイル名
    var assetFileName: String? {
        let components: [String] = components(separatedBy: ".")
        guard let first: String = components.first, !first.isEmpty else {
            return nil
        }
        // 例外処理
        let isWork: Bool = components.dropFirst().first == "83f879de153b7078c66db384c251d126"
        let name: String = isWork ? "work" : first.capture(pattern: #"([a-f0-9]{64})"#, group: 1) ?? first
        guard components.count > 1, let pathExtension: String = components.last, !pathExtension.isEmpty else {
            return name
        }
        return "\(name).\(pathExtension)"
    }
}
