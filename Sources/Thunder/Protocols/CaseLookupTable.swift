//
//  CaseLookupTable.swift
//  Thunder
//
//  Copyright © 2024 Magi, Corporation. All rights reserved.
//

import Foundation
import os

/// ジェネリック型は`static`な格納プロパティを持てないため、型をキーにしてテーブルを保持する
private enum CaseLookupRegistry {
    /// 全ての読み書きはこのロックを通して行う
    private static let tables: OSAllocatedUnfairLock<[ObjectIdentifier: any Sendable]> = .init(initialState: [:])

    static func table<Value: UndefinedRawRepresentable>() -> CaseLookupTable<Value> {
        let key: ObjectIdentifier = .init(Value.self)
        if let table = tables.withLock({ $0[key] }) as? CaseLookupTable<Value> {
            return table
        }
        // `allCases`の初期化中に別の型のテーブルが必要になってもデッドロックしないよう、ロックの外で生成する
        let table: CaseLookupTable<Value> = .init()
        tables.withLock({ $0[key] = table })
        return table
    }
}

/// `UndefinedRawRepresentable`の`rawValue`から値と`allCases`内の位置をO(1)で引くためのテーブル
///
/// 生成後は不変なので、`@unchecked Sendable`でもロックなしで読み取れる
internal final class CaseLookupTable<Value: UndefinedRawRepresentable>: @unchecked Sendable {
    internal struct Entry {
        let value: Value
        let index: Value.AllCases.Index
    }

    /// 型ごとに一度だけ生成される共有テーブル
    internal static var shared: CaseLookupTable<Value> {
        CaseLookupRegistry.table()
    }

    private let entries: [Value.RawValue: Entry]

    fileprivate init() {
        let allCases: Value.AllCases = Value.allCases
        var entries: [Value.RawValue: Entry] = .init(minimumCapacity: allCases.count)
        for (index, value) in zip(allCases.indices, allCases) where entries[value.rawValue] == nil {
            // `rawValue`が重複した場合は線形探索と同様に先頭を優先する
            entries[value.rawValue] = .init(value: value, index: index)
        }
        self.entries = entries
    }

    internal subscript(rawValue: Value.RawValue) -> Entry? {
        entries[rawValue]
    }
}
