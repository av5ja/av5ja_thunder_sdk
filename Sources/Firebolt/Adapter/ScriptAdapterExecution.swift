//
//  ScriptAdapterExecution.swift
//  Firebolt
//
//  Created by tkgstrator on 2027/01/02.
//  Copyright © 2027 Magi, Corporation. All rights reserved.
//

import Foundation
import os

/// リモートスクリプトの実行中にプロセスが強制終了されたことを、次回の起動時に検出するためのマーカー
internal final class ExecutionMarker: Sendable {
    private static let maximumBytes: Int = 65_536

    private let url: URL
    /// 実行中のスクリプト。複数のエグゼキューターが同時に動いていても、片方の終了でマーカーを消さない
    private let running: OSAllocatedUnfairLock<[String]> = .init(initialState: [])

    init(directory: URL) {
        url = directory.appendingPathComponent("executing-sha.marker", isDirectory: false)
    }

    func begin(_ sha256: String) throws {
        try running.withLock { running in
            do {
                try AdapterFile.write(Data((running + [sha256]).joined(separator: "\n").utf8), to: url)
            } catch {
                throw ScriptAdapterFault.storageUnavailable
            }
            running.append(sha256)
        }
    }

    func end(_ sha256: String) {
        running.withLock { running in
            if let index: Int = running.lastIndex(of: sha256) {
                running.remove(at: index)
            }
            if running.isEmpty {
                try? FileManager.default.removeItem(at: url)
            } else {
                try? AdapterFile.write(Data(running.joined(separator: "\n").utf8), to: url)
            }
        }
    }

    /// 前回の起動時に残されたマーカーを読み込む。結果を保存してから`clear()`で削除する
    /// - Throws: マーカーが存在するのに読み込めない場合
    func pending() throws -> Set<String> {
        try running.withLock { running in
            guard running.isEmpty, let data: Data = try AdapterFile.read(url, maximumBytes: Self.maximumBytes) else {
                return []
            }
            return Set(data.split(separator: 0x0A).compactMap { String(data: $0, encoding: .utf8) }.filter(\.isLowercaseSHA256))
        }
    }

    func clear() {
        running.withLock { running in
            if running.isEmpty {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
}

/// 最初の結果だけを採用する`CheckedContinuation`
internal final class OneShotGate<T: Sendable>: Sendable {
    private struct State {
        var continuation: CheckedContinuation<T, any Error>?
        var result: Result<T, any Error>?
    }

    private let state: OSAllocatedUnfairLock<State> = .init(initialState: .init())

    var isFinished: Bool {
        state.withLock { $0.result != nil }
    }

    func install(_ continuation: CheckedContinuation<T, any Error>) {
        let result: Result<T, any Error>? = state.withLock { state in
            if state.result == nil {
                state.continuation = continuation
            }
            return state.result
        }
        if let result {
            continuation.resume(with: result)
        }
    }

    /// - Returns: `result`が採用された場合は`true`、既に完了している場合は`false`
    @discardableResult
    func finish(_ result: Result<T, any Error>) -> Bool {
        let (isAccepted, continuation): (Bool, CheckedContinuation<T, any Error>?) = state.withLock { state in
            guard state.result == nil else {
                return (false, nil)
            }
            state.result = result
            defer { state.continuation = nil }
            return (true, state.continuation)
        }
        // 再入によるデッドロックを避けるため、ロックの外で再開する
        continuation?.resume(with: result)
        return isAccepted
    }
}

/// リモートスクリプトを実行する権利と、タイムアウトして破棄されたエグゼキューターの数を管理する
///
/// JavaScriptCoreには強制終了の公開APIがなく、破棄したスレッドは戻ってこない可能性がある。
/// リモートスクリプトはプロセス全体で同時に1つしか実行せず、1つでも破棄した場合は、プロセスが終了するまで利用しない
internal final class AbandonedExecutorTracker: Sendable {
    private struct State {
        var abandonedCount: Int = 0
        var isRemoteSlotHeld: Bool = false
        var waiters: [OneShotGate<Void>] = []
    }

    static let shared: AbandonedExecutorTracker = .init()

    private let state: OSAllocatedUnfairLock<State> = .init(initialState: .init())

    var abandonedCount: Int {
        state.withLock { $0.abandonedCount }
    }

    var isBundledOnly: Bool {
        abandonedCount >= 1
    }

    /// これ以上スレッドを失わないように、新しいエグゼキューターの作成を止める必要があるかどうか
    var isExhausted: Bool {
        abandonedCount > 1
    }

    /// リモートスクリプトを実行する権利を、先着順に1つだけ与える。成功した場合は必ず`releaseRemoteSlot()`を呼び出すこと
    /// - Throws: 既にエグゼキューターを破棄しているか、待っている間に破棄された場合は`generationUnavailable`
    func acquireRemoteSlot() async throws {
        try Task.checkCancellation()
        let gate: OneShotGate<Void> = .init()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                gate.install(continuation)
                enqueue(gate)
            }
        } onCancel: {
            gate.finish(.failure(CancellationError()))
        }
    }

    func releaseRemoteSlot() {
        while true {
            let next: OneShotGate<Void>? = state.withLock { state in
                guard state.abandonedCount == 0, !state.waiters.isEmpty else {
                    state.isRemoteSlotHeld = false
                    return nil
                }
                return state.waiters.removeFirst()
            }
            // キャンセル済みの呼び出しは読み飛ばす
            guard let next, !next.finish(.success(())) else {
                return
            }
        }
    }

    /// - Returns: 実行する権利を待っていた呼び出し。ロックの外で`generationUnavailable`で完了させること
    func recordAbandonment() -> [OneShotGate<Void>] {
        state.withLock { state in
            state.abandonedCount += 1
            defer { state.waiters.removeAll() }
            return state.waiters
        }
    }

    private func enqueue(_ gate: OneShotGate<Void>) {
        let result: Result<Void, any Error>? = state.withLock { state in
            guard state.abandonedCount == 0 else {
                return .failure(ScriptAdapterFault.generationUnavailable)
            }
            guard !state.isRemoteSlotHeld else {
                state.waiters.append(gate)
                return nil
            }
            state.isRemoteSlotHeld = true
            return .success(())
        }
        // 権利を得る前にキャンセルされていた場合は、次の呼び出しに渡す
        if let result, !gate.finish(result), case .success = result {
            releaseRemoteSlot()
        }
    }
}
