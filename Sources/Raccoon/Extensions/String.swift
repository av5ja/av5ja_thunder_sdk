//
//  String.swift
//  Raccoon
//
//  Created by tkgstrator on 2023/12/30
//  Copyright © 2023 Magi Corporation. All rights reserved.
//

import Foundation
import os

/// 正規表現のコンパイルは高コストなので、パターンごとに一度だけ行う
///
/// パターンはモジュール内の固定文字列のみなので、件数の上限は設けない
private enum RegularExpressionCache {
    /// 全ての読み書きはこのロックを通して行う
    private static let expressions: OSAllocatedUnfairLock<[String: NSRegularExpression]> = .init(initialState: [:])

    /// パターンが不正な場合は`nil`を返す
    static func expression(for pattern: String) -> NSRegularExpression? {
        if let expression = expressions.withLock({ $0[pattern] }) {
            return expression
        }
        // 他のスレッドを待たせないよう、ロックの外でコンパイルする
        guard let expression = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }
        expressions.withLock({ $0[pattern] = expression })
        return expression
    }
}

extension String {
    /// 正規表現でマッチングし、合致した文字列をグループを指定して返す
    func capture(pattern: String, group: Int) -> String? {
        capture(pattern: pattern, group: [group]).first
    }

    /// 正規表現でマッチングし、合致した文字列をグループを指定して返す
    ///
    /// 存在しないグループやマッチに参加しなかったグループは結果に含まれない
    func capture(pattern: String, group: [Int]) -> [String] {
        guard let regex: NSRegularExpression = RegularExpressionCache.expression(for: pattern),
              let match: NSTextCheckingResult = regex.firstMatch(in: self, range: utf16Range)
        else {
            return []
        }
        return group.compactMap({ index in
            guard (0 ..< match.numberOfRanges).contains(index) else {
                return nil
            }
            return substring(in: match.range(at: index))
        })
    }

    /// 正規表現でマッチングし、合致した文字列を全て返す
    func capture(pattern: String) -> [String] {
        guard let regex: NSRegularExpression = RegularExpressionCache.expression(for: pattern) else {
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

    var pascalCase: String {
        if let first: String = components(separatedBy: ".").first {
            return first.components(separatedBy: CharacterSet(charactersIn: "-_")).map({ $0.capitalized }).joined()
        }
        return components(separatedBy: CharacterSet(charactersIn: "-_")).map({ $0.capitalized }).joined()
    }
}
