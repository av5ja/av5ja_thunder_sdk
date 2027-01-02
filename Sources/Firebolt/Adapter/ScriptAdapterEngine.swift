//
//  ScriptAdapterEngine.swift
//  Firebolt
//
//  Created by tkgstrator on 2027/01/02.
//  Copyright © 2027 Magi, Corporation. All rights reserved.
//

import Foundation
import JavaScriptCore
import os

/// 専用のシリアルキューで1つのスクリプトを実行する
///
/// `@unchecked Sendable`: `context`・`metadata`・`callCount`は`queue`上でのみアクセスし、それ以外は`let`かロックで保護されている
internal final class JSCExecutor: @unchecked Sendable {
    private struct State {
        var isAbandoned: Bool = false
        var runningId: UUID?
        var pending: [UUID: @Sendable () -> Void] = [:]
    }

    static let maximumPayloadBytes: Int = 16_777_216
    private static let evaluationTimeout: TimeInterval = 2
    private static let watchdogTicks: Int = 20

    private let script: Data
    let sha256: String
    private let tracker: AbandonedExecutorTracker
    private let marker: ExecutionMarker?
    private let queue: DispatchQueue = .init(label: "com.av5ja.firebolt.jsc.\(UUID().uuidString)", qos: .userInitiated)
    private let state: OSAllocatedUnfairLock<State> = .init(initialState: .init())
    private var context: JSContext?
    private var metadata: AdapterMetadata?
    private var callCount: Int = 0

    var isAbandoned: Bool {
        state.withLock { $0.isAbandoned }
    }

    /// 破棄されたあとも、JSがスレッドを占有し続けているかどうか
    var isStuck: Bool {
        state.withLock { $0.isAbandoned && $0.runningId != nil }
    }

    /// - Parameter marker: リモートスクリプトの場合は必ず指定する
    init(script: Data, sha256: String, tracker: AbandonedExecutorTracker, marker: ExecutionMarker?) {
        self.script = script
        self.sha256 = sha256
        self.tracker = tracker
        self.marker = marker
    }

    /// スクリプトを評価してメタデータを返す。評価済みの場合は何もしない
    @discardableResult
    func prepare() async throws -> AdapterMetadata {
        try await run(timeout: Self.evaluationTimeout) { [self] in try evaluate() }
        return try await run(timeout: Self.evaluationTimeout) { [self] in try loadMetadata() }
    }

    func transform(route: ScriptAdapterRoute, json: String, timeout: TimeInterval) async throws -> Data {
        try await run(timeout: timeout) { [self] in try callTransform(route: route, json: json) }
    }

    /// `acquireRemoteSlot()`で得た権利を返却する
    ///
    /// キャンセルされた呼び出しはJSの終了を待たずに戻るので、実行中のJSが終わってから返却する
    func releaseRemoteSlot() {
        queue.async { [tracker] in tracker.releaseRemoteSlot() }
    }

    /// タイムアウトはキューでの待ち時間を含まず、実行が始まってから計測する
    private func run<T: Sendable>(timeout: TimeInterval, operation: @escaping @Sendable () throws -> T) async throws -> T {
        try Task.checkCancellation()
        let gate: OneShotGate<T> = .init()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                gate.install(continuation)
                enqueue(gate, timeout: timeout, operation: operation)
            }
        } onCancel: {
            gate.finish(.failure(CancellationError()))
        }
    }

    private func enqueue<T: Sendable>(_ gate: OneShotGate<T>, timeout: TimeInterval, operation: @escaping @Sendable () throws -> T) {
        let id: UUID = .init()
        let isAccepted: Bool = state.withLock { state in
            guard !state.isAbandoned else {
                return false
            }
            state.pending[id] = { gate.finish(.failure(ScriptAdapterFault.executorDetached)) }
            return true
        }
        guard isAccepted else {
            gate.finish(.failure(ScriptAdapterFault.executorDetached))
            return
        }
        queue.async { [self] in
            let canStart: Bool = state.withLock { state in
                guard state.pending.removeValue(forKey: id) != nil, !gate.isFinished else {
                    return false
                }
                state.runningId = id
                return true
            }
            guard canStart else {
                return
            }
            let watchdog: any DispatchSourceTimer = makeWatchdog(id: id, timeout: timeout) {
                gate.finish(.failure(ScriptAdapterFault.executorTimeout))
            }
            let result: Result<T, any Error> = .init { try autoreleasepool { try operation() } }
            state.withLock { $0.runningId = nil }
            watchdog.cancel()
            gate.finish(result)
        }
    }

    /// 実行中にアプリがサスペンドされても誤検出しないように、経過時刻ではなくタイマーが発火した回数で判定する
    private func makeWatchdog(id: UUID, timeout: TimeInterval, onTimeout: @escaping @Sendable () -> Void) -> any DispatchSourceTimer {
        let interval: TimeInterval = timeout / Double(Self.watchdogTicks)
        let ticks: OSAllocatedUnfairLock<Int> = .init(initialState: 0)
        let timer: any DispatchSourceTimer = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in
            let isExpired: Bool = ticks.withLock { ticks in
                ticks += 1
                return ticks == Self.watchdogTicks
            }
            if isExpired {
                self?.abandon(id: id, onTimeout: onTimeout)
            }
        }
        timer.resume()
        return timer
    }

    private func abandon(id: UUID, onTimeout: () -> Void) {
        typealias Abandoned = (pending: [@Sendable () -> Void], waiters: [OneShotGate<Void>])
        let abandoned: Abandoned? = state.withLock { state in
            guard state.runningId == id, !state.isAbandoned else {
                return nil
            }
            state.isAbandoned = true
            defer { state.pending.removeAll() }
            // JSが直後に終了しても、次の呼び出しに権利が渡る前に記録する
            return (Array(state.pending.values), tracker.recordAbandonment())
        }
        guard let abandoned else {
            return
        }
        onTimeout()
        abandoned.pending.forEach { $0() }
        abandoned.waiters.forEach { $0.finish(.failure(ScriptAdapterFault.generationUnavailable)) }
    }
}

/// スクリプトの世代ごとにエグゼキューターを管理し、変換を実行する
internal actor ScriptAdapterEngine {
    static let shared: ScriptAdapterEngine = .init()

    private let store: ScriptAdapterStore
    /// 同梱版とリモート版を1つずつ保持する。古い世代のコンテキストは保持し続けない
    private var executors: [AdapterGeneration.SourceKind: JSCExecutor] = [:]

    init(store: ScriptAdapterStore = .shared()) {
        self.store = store
    }

    /// 現在有効な世代。呼び出し元は処理が終わるまで同じ世代を使い続ける
    func currentGeneration() async throws -> AdapterGeneration {
        try await store.currentGeneration()
    }

    func bundledGeneration() async throws -> AdapterGeneration {
        try await store.bundledGeneration()
    }

    /// SplatNet3のレスポンスを変換する。出力は`ScriptAdapterOutputValidator`で検証してから利用すること
    /// - Throws: `ScriptAdapterFault`または`CancellationError`
    func transform(route: ScriptAdapterRoute, rawData: Data, generation: AdapterGeneration) async throws -> Data {
        guard rawData.count <= JSCExecutor.maximumPayloadBytes, let json: String = .init(data: rawData, encoding: .utf8) else {
            throw ScriptAdapterFault.inputInvalid
        }
        do {
            return try await execute(route: route, json: json, generation: generation)
        } catch ScriptAdapterFault.executorDetached {
            // 同じキューで待っていた他の呼び出しがタイムアウトしただけなので、新しいエグゼキューターで1回だけやり直す
            return try await execute(route: route, json: json, generation: generation)
        }
    }

    /// 同梱版では成功する入力に失敗したスクリプトを、今後利用しないようにする
    func quarantine(_ generation: AdapterGeneration) async {
        guard generation.source == .cached else {
            return
        }
        if executors[.cached]?.sha256 == generation.sha256 {
            executors[.cached] = nil
        }
        await store.quarantine(generation.sha256)
    }

    @discardableResult
    func refreshIfNeeded() async -> AdapterRefreshOutcome {
        await store.refreshIfNeeded()
    }

    @discardableResult
    func forceRefreshIfAllowed() async -> AdapterRefreshOutcome {
        await store.forceRefreshIfAllowed()
    }

    private func execute(route: ScriptAdapterRoute, json: String, generation: AdapterGeneration) async throws -> Data {
        try await checkEligibility(of: generation)
        let executor: JSCExecutor = try executor(for: generation)
        let isRemote: Bool = generation.source == .cached
        if isRemote {
            try await store.tracker.acquireRemoteSlot()
        }
        defer {
            if isRemote {
                executor.releaseRemoteSlot()
            }
        }
        do {
            // 待っている間に隔離された可能性があるので、実行する直前に毎回確認する
            try await checkEligibility(of: generation)
            try await executor.prepare()
            try await checkEligibility(of: generation)
            return try await executor.transform(route: route, json: json, timeout: route.timeout)
        } catch ScriptAdapterFault.executorTimeout {
            await quarantine(generation)
            throw ScriptAdapterFault.executorTimeout
        }
    }

    private func checkEligibility(of generation: AdapterGeneration) async throws {
        guard generation.source == .cached else {
            return
        }
        guard await store.canExecute(generation.sha256) else {
            throw ScriptAdapterFault.generationUnavailable
        }
    }

    private func executor(for generation: AdapterGeneration) throws -> JSCExecutor {
        if let executor: JSCExecutor = executors[generation.source], executor.sha256 == generation.sha256 {
            if !executor.isAbandoned {
                return executor
            }
            guard !(executor.isStuck && store.tracker.isExhausted) else {
                throw ScriptAdapterFault.executorTimeout
            }
        }
        let executor: JSCExecutor = .init(
            script: generation.scriptData,
            sha256: generation.sha256,
            tracker: store.tracker,
            marker: generation.source == .cached ? store.marker : nil
        )
        executors[generation.source] = executor
        return executor
    }
}

// MARK: - JSCExecutor (`queue`上でのみ呼び出す)

private extension JSCExecutor {
    func evaluate() throws {
        guard context == nil else {
            return
        }
        guard let source: String = .init(data: script, encoding: .utf8),
              let virtualMachine: JSVirtualMachine = .init(),
              let context: JSContext = .init(virtualMachine: virtualMachine)
        else {
            throw ScriptAdapterFault.invalidOutput
        }
        try withMarker {
            context.evaluateScript(source)
            try throwIfNeeded(context)
        }
        self.context = context
    }

    func loadMetadata() throws -> AdapterMetadata {
        if let metadata {
            return metadata
        }
        let metadata: AdapterMetadata = try withMarker {
            let (context, adapter) = try adapterObject()
            let schemaVersion: JSValue? = adapter.forProperty("schemaVersion")
            let adapterVersion: JSValue? = adapter.forProperty("adapterVersion")
            let transform: JSValue? = adapter.forProperty("transform")
            try throwIfNeeded(context)
            guard let schemaVersion, schemaVersion.isNumber,
                  let adapterVersion, adapterVersion.isString,
                  let transform, transform.isObject,
                  JSObjectIsFunction(context.jsGlobalContextRef, transform.jsValueRef)
            else {
                throw ScriptAdapterFault.invalidOutput
            }
            let json: JSValue? = adapter.invokeMethod("metadata", withArguments: [])
            return try AdapterMetadata(
                schemaVersion: schemaVersion.toDouble(),
                adapterVersion: adapterVersion.toString(),
                metadataJSON: string(from: json, in: context)
            )
        }
        self.metadata = metadata
        return metadata
    }

    func callTransform(route: ScriptAdapterRoute, json: String) throws -> Data {
        try withMarker {
            let (context, adapter) = try adapterObject()
            callCount += 1
            defer {
                if route == .results || callCount.isMultiple(of: 16) {
                    JSGarbageCollect(context.jsGlobalContextRef)
                }
            }
            // プリミティブ以外は渡さない
            let output: JSValue? = adapter.invokeMethod("transform", withArguments: [route.rawValue, json, route.budgetMilliseconds])
            let data: Data = try .init(string(from: output, in: context).utf8)
            guard data.count <= Self.maximumPayloadBytes else {
                throw ScriptAdapterFault.outputTooLarge
            }
            return data
        }
    }

    func withMarker<T>(_ body: () throws -> T) throws -> T {
        try marker?.begin(sha256)
        defer { marker?.end(sha256) }
        return try body()
    }

    func adapterObject() throws -> (context: JSContext, adapter: JSValue) {
        guard let context, let adapter: JSValue = context.objectForKeyedSubscript("SplatNet3Adapter"), adapter.isObject else {
            throw ScriptAdapterFault.invalidOutput
        }
        return (context, adapter)
    }

    func string(from value: JSValue?, in context: JSContext) throws -> String {
        try throwIfNeeded(context)
        guard let value, value.isString else {
            throw ScriptAdapterFault.invalidOutput
        }
        // UTF-16の長さはUTF-8のバイト数を超えないので、Swiftの文字列に変換する前に判定できる
        guard value.forProperty("length").toDouble() <= Double(Self.maximumPayloadBytes) else {
            throw ScriptAdapterFault.outputTooLarge
        }
        return value.toString()
    }

    /// 例外の文字列は既知のコードの判定にだけ利用し、外には出さない
    func throwIfNeeded(_ context: JSContext) throws {
        guard let exception: JSValue = context.exception else {
            return
        }
        context.exception = nil
        throw ScriptAdapterFault(exceptionText: exception.toString() ?? "")
    }
}
