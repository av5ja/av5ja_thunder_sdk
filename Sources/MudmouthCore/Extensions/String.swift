//
//  String.swift
//  MudmouthCore
//
//  Created by tkgstrator on 2022/11/26.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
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
    func capture(pattern: String, group: Int) -> String? {
        capture(pattern: pattern, group: [group]).first
    }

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

    func capture(pattern: String) -> [String] {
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
