//
//  String.swift
//  Firebolt
//
//  Created by tkgstrator on 2021/11/20.
//  Copyright © 2021 Magi, Corporation. All rights reserved.
//

import Foundation
import os

/// コンパイル済みの正規表現のキャッシュ
///
/// `NSRegularExpression`は不変でスレッドセーフなので、複数のスレッドから同じインスタンスを利用できる
internal enum RegexCache {
    /// 動的に生成されたパターンで無制限に増えないようにするための上限
    static let capacity: Int = 64

    private static let storage: OSAllocatedUnfairLock<[String: NSRegularExpression]> = .init(uncheckedState: [:])

    /// 不正なパターンの場合は`nil`を返す
    static func regex(for pattern: String) -> NSRegularExpression? {
        if let cached: NSRegularExpression = storage.withLockUnchecked({ $0[pattern] }) {
            return cached
        }
        // コンパイルは重いのでロックの外で行う。競合した場合は先に保存された方を利用する
        guard let compiled: NSRegularExpression = try? .init(pattern: pattern) else {
            return nil
        }
        return storage.withLockUnchecked({ storage in
            if let cached: NSRegularExpression = storage[pattern] {
                return cached
            }
            if storage.count >= capacity {
                storage.removeAll(keepingCapacity: true)
            }
            storage[pattern] = compiled
            return compiled
        })
    }
}

extension String {
    /// Base64URL文字列(パディングなし)に変換する
    var base64EncodedString: String {
        Data(utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
    }
    
    /// Base64またはBase64URL文字列から復号する
    ///
    /// 不正な文字や長さ、UTF-8として解釈できないデータの場合は`nil`を返す
    var base64DecodedString: String? {
        let base64: String = replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let padding: String = .init(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data: Data = .init(base64Encoded: base64 + padding) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
    
    /// 正規表現でマッチングし、合致した文字列をグループを指定して返す
    func capture(pattern: String, group: Int) -> String? {
        capture(pattern: pattern, group: [group]).first
    }

    /// 正規表現でマッチングし、合致した文字列をグループを指定して返す
    ///
    /// 存在しないグループやマッチに参加しなかったグループは結果に含まれない
    func capture(pattern: String, group: [Int]) -> [String] {
        guard let regex: NSRegularExpression = RegexCache.regex(for: pattern),
              let match: NSTextCheckingResult = regex.firstMatch(in: self, range: utf16Range)
        else {
            return []
        }
        return group.compactMap({ index in
            guard (0..<match.numberOfRanges).contains(index) else {
                return nil
            }
            return substring(in: match.range(at: index))
        })
    }

    /// 正規表現でマッチングし、合致した文字列を全て返す
    public func capture(pattern: String) -> [String] {
        guard let regex: NSRegularExpression = RegexCache.regex(for: pattern) else {
            return []
        }
        return regex.matches(in: self, range: utf16Range).compactMap({ substring(in: $0.range) })
    }

    /// NSRangeはUTF-16単位なので`count`ではなく`utf16.count`を使う
    private var utf16Range: NSRange {
        NSRange(location: 0, length: utf16.count)
    }

    private func substring(in range: NSRange) -> String? {
        guard range.location != NSNotFound, let range: Range<String.Index> = .init(range, in: self) else {
            return nil
        }
        return String(self[range])
    }
}
