//
//  Sequence.swift
//  Firebolt
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import Foundation

extension Sequence {
    /// 同時実行数を制限しつつ並列に変換する
    ///
    /// 結果の順序は元の順序と一致する。どれか一つでも失敗すると残りをキャンセルしてそのエラーを投げる
    func concurrentMap<T>(maxConcurrentTasks: Int, _ transform: @escaping (Element) async throws -> T) async throws -> [T] {
        try await withThrowingTaskGroup(of: (offset: Int, value: T).self, body: { group in
            var iterator = enumerated().makeIterator()
            var results: [Int: T] = [:]

            func addNextTask() {
                guard let (offset, element) = iterator.next() else {
                    return
                }
                group.addTask(operation: {
                    (offset, try await transform(element))
                })
            }

            for _ in 0..<Swift.max(1, maxConcurrentTasks) {
                addNextTask()
            }
            while let result = try await group.next() {
                results[result.offset] = result.value
                addNextTask()
            }
            return results.sorted(by: { $0.key < $1.key }).map(\.value)
        })
    }
}
