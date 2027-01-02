//
//  ScriptAdapterStore.swift
//  Firebolt
//
//  Created by tkgstrator on 2027/01/02.
//  Copyright © 2027 Magi, Corporation. All rights reserved.
//

import Foundation
import os
import QuantumLeapLogging
import Thunder

/// 署名付きスクリプトのダウンロード・検証・保存を行う
internal actor ScriptAdapterStore {
    private static let registry: OSAllocatedUnfairLock<[String: ScriptAdapterStore]> = .init(initialState: [:])
    private static let passiveInterval: TimeInterval = 21_600
    private static let cooldownInterval: TimeInterval = 300
    private static let maximumEnvelopeBytes: Int = 524_288

    nonisolated let tracker: AbandonedExecutorTracker
    nonisolated let marker: ExecutionMarker

    private let configuration: Configuration
    private let envelopeURL: URL
    /// 読み込みに成功するまでは`nil`。この間はリモートスクリプトを利用しない
    private var state: AdapterSecurityState?
    /// メモリ上の`state`に、保存できていない変更が含まれているかどうか
    private var hasUnsavedState: Bool = false
    /// セキュリティ状態を読み込めない、または保存できない。復旧するまでは同梱版だけを利用する
    private(set) var isSecurityStateCompromised: Bool = false
    private var bundled: AdapterGeneration?
    private var active: AdapterGeneration?
    private var isBootstrapped: Bool = false
    private var bootstrapTask: Task<Void, Never>?
    private var inFlightRefresh: Task<AdapterRefreshOutcome, Never>?
    private var lastFailedAt: Date?

    /// 同じディレクトリに複数のインスタンスを作成すると書き込みが競合するので、通常は`shared(for:)`を利用する
    init(configuration: Configuration) {
        self.configuration = configuration
        tracker = configuration.tracker
        marker = .init(directory: configuration.metadataDirectory)
        envelopeURL = configuration.cacheDirectory.appendingPathComponent("active-envelope.json", isDirectory: false)
    }

    /// キャッシュディレクトリごとに共有されるインスタンスを返す
    static func shared(for cacheDirectory: URL = Configuration.defaultCacheDirectory) -> ScriptAdapterStore {
        // シンボリックリンクは存在するパスしか解決できない
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let directory: URL = cacheDirectory.resolvingSymlinksInPath().standardizedFileURL
        return registry.withLock { registry in
            if let store: ScriptAdapterStore = registry[directory.path] {
                return store
            }
            let store: ScriptAdapterStore = .init(configuration: .init(cacheDirectory: directory))
            registry[directory.path] = store
            return store
        }
    }

    func currentGeneration() async throws -> AdapterGeneration {
        let bundled: AdapterGeneration = try await bundledGeneration()
        guard let active, canExecute(active.sha256) else {
            return bundled
        }
        return active
    }

    func bundledGeneration() async throws -> AdapterGeneration {
        await bootstrapIfNeeded()
        return try await loadBundled()
    }

    /// リモートスクリプトを実行してよいかどうか
    func canExecute(_ sha256: String) -> Bool {
        guard !tracker.isBundledOnly, !isSecurityStateCompromised, let state else {
            return false
        }
        return !state.quarantinedSHAs.contains(sha256)
    }

    func quarantine(_ sha256: String) {
        guard sha256 != bundled?.sha256 else {
            return
        }
        Logger.warning("Script adapter quarantined: \(sha256)")
        do {
            try persistSecurityState { $0.quarantinedSHAs.insert(sha256) }
        } catch {
            // 保存できなくても、プロセスが終了するまでは隔離する。次の保存が成功するまで更新は行われない
            state?.quarantinedSHAs.insert(sha256)
            hasUnsavedState = true
        }
        if active?.sha256 == sha256 {
            evict()
        }
    }

    func refreshIfNeeded() async -> AdapterRefreshOutcome {
        await refresh(isForced: false)
    }

    func forceRefreshIfAllowed() async -> AdapterRefreshOutcome {
        await refresh(isForced: true)
    }
}

// MARK: - 起動時の読み込み

private extension ScriptAdapterStore {
    func bootstrapIfNeeded() async {
        guard !isBootstrapped else {
            return
        }
        let task: Task<Void, Never> = bootstrapTask ?? Task { await bootstrap() }
        bootstrapTask = task
        await task.value
    }

    func bootstrap() async {
        defer { bootstrapTask = nil }
        do {
            try loadState()
            let bundled: AdapterGeneration = try await loadBundled()
            active = try await loadCached(bundledVersion: bundled.version)
            isBootstrapped = true
        } catch {
            // Keychainがロックされている場合などは、次の呼び出しでやり直す。それまでは同梱版だけを利用する
            Logger.warning("Script adapter bootstrap deferred")
        }
    }

    /// 読み込みか保存に失敗した場合は、空の状態で上書きせずに失敗させる。バージョンの下限や隔離の記録を失わないようにするため
    func loadState() throws {
        guard state == nil else {
            return
        }
        do {
            var next: AdapterSecurityState = try configuration.stateStore.load() ?? .init(keyEpoch: configuration.keyEpoch)
            if next.keyEpoch != configuration.keyEpoch {
                next.keyEpoch = configuration.keyEpoch
                next.highestAcceptedVersion = nil
            }
            for sha256 in try marker.pending() {
                next.crashStrikes[sha256, default: 0] += 1
                if next.crashStrikes[sha256, default: 0] >= 2 {
                    next.quarantinedSHAs.insert(sha256)
                }
            }
            try configuration.stateStore.save(next)
            state = next
            isSecurityStateCompromised = false
            // 保存する前に削除すると、強制終了の記録が失われる
            marker.clear()
        } catch {
            isSecurityStateCompromised = true
            throw ScriptAdapterFault.storageUnavailable
        }
    }

    func loadBundled() async throws -> AdapterGeneration {
        if let bundled {
            return bundled
        }
        guard !tracker.isExhausted else {
            throw ScriptAdapterFault.executorTimeout
        }
        let script: Data = try configuration.resources.script()
        let executor: JSCExecutor = .init(script: script, sha256: script.sha256HexString, tracker: tracker, marker: nil)
        let generation: AdapterGeneration = try await .init(source: .bundled, script: script, metadata: executor.prepare())
        bundled = generation
        return generation
    }

    /// 検証に失敗したキャッシュは削除して`nil`を返す
    func loadCached(bundledVersion: SemVer) async throws -> AdapterGeneration? {
        guard !tracker.isBundledOnly else {
            return nil
        }
        do {
            guard let data: Data = try AdapterFile.read(envelopeURL, maximumBytes: Self.maximumEnvelopeBytes) else {
                return nil
            }
            guard let envelope: AdapterEnvelope = try? JSONDecoder().decode(AdapterEnvelope.self, from: data),
                  envelope.envelopeVersion == AdapterEnvelope.supportedVersion,
                  let script: Data = .init(base64Encoded: envelope.scriptBase64)
            else {
                throw ScriptAdapterFault.invalidManifest
            }
            let manifest: ScriptAdapterManifest = envelope.manifest
            let version: SemVer = try verifier.verify(manifest).version
            try verifier.verify(script, manifest: manifest)
            guard version > bundledVersion, floor.map({ version >= $0 }) ?? true else {
                throw ScriptAdapterFault.versionRejected
            }
            guard canExecute(manifest.scriptSHA256) else {
                throw ScriptAdapterFault.quarantined
            }
            let generation: AdapterGeneration = try await evaluate(script, version: version, runsSmokeTest: false)
            // 前回の書き込みの途中で終了していても、受け入れたバージョンの下限を維持する
            if floor != version {
                try persistSecurityState { $0.highestAcceptedVersion = version.description }
            }
            return generation
        } catch ScriptAdapterFault.storageUnavailable, ScriptAdapterFault.generationUnavailable {
            // スクリプトの問題ではないので削除しない
            return nil
        } catch let fault as ScriptAdapterFault {
            Logger.warning("Script adapter cache evicted: \(fault.code)")
            evict()
            return nil
        }
    }
}

// MARK: - 更新

private extension ScriptAdapterStore {
    func refresh(isForced: Bool) async -> AdapterRefreshOutcome {
        await bootstrapIfNeeded()
        guard isBootstrapped, !isSecurityStateCompromised, let state, configuration.remoteUpdatesEnabled, !configuration.pinnedKeys.isEmpty, !tracker.isBundledOnly else {
            return .disabled
        }
        if let inFlightRefresh {
            return await inFlightRefresh.value
        }
        let isDue: Bool = isForced
            ? isExpired(state.lastForcedRefreshAt, interval: Self.cooldownInterval)
            : isExpired(state.lastCheckedAt, interval: Self.passiveInterval) && isExpired(lastFailedAt, interval: Self.cooldownInterval)
        guard isDue else {
            return .throttled
        }
        if isForced {
            do {
                try persistSecurityState { $0.lastForcedRefreshAt = configuration.now() }
            } catch {
                return .failed(.storageUnavailable)
            }
        }
        let task: Task<AdapterRefreshOutcome, Never> = .init { await performRefresh() }
        inFlightRefresh = task
        return await task.value
    }

    func performRefresh() async -> AdapterRefreshOutcome {
        defer { inFlightRefresh = nil }
        do {
            let isUpdated: Bool = try await install()
            if !isUpdated {
                try persistSecurityState { $0.lastCheckedAt = configuration.now() }
            }
            lastFailedAt = nil
            return isUpdated ? .updated : .upToDate
        } catch {
            let fault: ScriptAdapterFault = error as? ScriptAdapterFault ?? .storageUnavailable
            Logger.warning("Script adapter refresh failed: \(fault.code)")
            lastFailedAt = configuration.now()
            return .failed(fault)
        }
    }

    /// - Returns: 新しいスクリプトを有効化した場合は`true`、更新がない場合は`false`
    func install() async throws -> Bool {
        let manifestURL: URL = configuration.manifestURL()
        guard ThunderEndpoint.isAllowedAdapterURL(manifestURL, manifestURL: manifestURL) else {
            throw ScriptAdapterFault.invalidManifest
        }
        let data: Data = try await configuration.fetcher.fetch(manifestURL, maximumBytes: BoundedBytesFetcher.maximumManifestBytes)
        guard let manifest: ScriptAdapterManifest = try? JSONDecoder().decode(ScriptAdapterManifest.self, from: data) else {
            throw ScriptAdapterFault.invalidManifest
        }
        let (version, scriptURL) = try verifier.verify(manifest)
        guard try isInstallable(manifest, version: version) else {
            return false
        }
        let script: Data = try await configuration.fetcher.fetch(scriptURL, maximumBytes: BoundedBytesFetcher.maximumScriptBytes)
        try verifier.verify(script, manifest: manifest)
        let generation: AdapterGeneration = try await evaluate(script, version: version, runsSmokeTest: true)
        // 検証している間に隔離や破棄が行われた可能性があるので、もう一度確認する
        guard !tracker.isBundledOnly, try isInstallable(manifest, version: version) else {
            throw ScriptAdapterFault.generationUnavailable
        }
        let envelope: AdapterEnvelope = .init(
            envelopeVersion: AdapterEnvelope.supportedVersion,
            manifest: manifest,
            scriptBase64: script.base64EncodedString()
        )
        try activate(generation, envelope: JSONEncoder().encode(envelope))
        return true
    }

    /// バージョンの下限を保存できた場合だけ有効化する
    func activate(_ generation: AdapterGeneration, envelope: Data) throws {
        let previous: AdapterSecurityState? = state
        try persistSecurityState { state in
            state.highestAcceptedVersion = generation.version.description
            state.lastCheckedAt = configuration.now()
        }
        do {
            try AdapterFile.write(envelope, to: envelopeURL)
        } catch {
            // 有効化していないバージョンを下限にすると、次回の更新で取得できなくなる
            try? persistSecurityState { $0 = previous ?? $0 }
            throw ScriptAdapterFault.storageUnavailable
        }
        active = generation
    }

    /// 更新がない場合は`false`を返す。同じバージョンで内容が異なる場合や、隔離済みの場合はエラーを投げる
    func isInstallable(_ manifest: ScriptAdapterManifest, version: SemVer) throws -> Bool {
        if let active, active.version == version {
            guard active.sha256 == manifest.scriptSHA256 else {
                throw ScriptAdapterFault.versionRejected
            }
            return false
        }
        guard state?.quarantinedSHAs.contains(manifest.scriptSHA256) == false else {
            throw ScriptAdapterFault.quarantined
        }
        // 配信中のバージョンが同梱版と同じ場合も含まれるので、エラーにはしない
        return [bundled?.version, floor].allSatisfy { $0.map { version > $0 } ?? true }
    }
}

// MARK: - 検証と状態の保存

private extension ScriptAdapterStore {
    /// 現在の`keyEpoch`で受け入れた最大のバージョン
    var floor: SemVer? {
        state?.highestAcceptedVersion.flatMap { SemVer($0) }
    }

    var verifier: ScriptAdapterVerifier {
        .init(pinnedKeys: configuration.pinnedKeys, sdkVersion: configuration.sdkVersion, manifestURL: configuration.manifestURL())
    }

    /// 検証済みのバイト列をそのまま評価する。エグゼキューターは使い捨てる
    /// - Throws: 他の呼び出しがタイムアウトしてリモートスクリプトが無効化された場合は`generationUnavailable`
    func evaluate(_ script: Data, version: SemVer, runsSmokeTest: Bool) async throws -> AdapterGeneration {
        let sha256: String = script.sha256HexString
        let executor: JSCExecutor = .init(script: script, sha256: sha256, tracker: tracker, marker: marker)
        try await tracker.acquireRemoteSlot()
        defer { executor.releaseRemoteSlot() }
        // ダウンロードや順番を待っている間に隔離された可能性がある
        guard canExecute(sha256) else {
            throw tracker.isBundledOnly ? ScriptAdapterFault.generationUnavailable : ScriptAdapterFault.quarantined
        }
        do {
            let metadata: AdapterMetadata = try await executor.prepare()
            guard metadata.version == version else {
                throw ScriptAdapterFault.invalidManifest
            }
            if runsSmokeTest {
                try await ScriptAdapterSmokeTest.run(on: executor, resources: configuration.resources)
            }
            return .init(source: .cached, script: script, metadata: metadata)
        } catch ScriptAdapterFault.executorTimeout {
            quarantine(sha256)
            throw ScriptAdapterFault.executorTimeout
        }
    }

    func evict() {
        active = nil
        try? FileManager.default.removeItem(at: envelopeURL)
    }

    /// 保存に成功した場合だけ、メモリ上の状態に反映する
    func persistSecurityState(_ body: (inout AdapterSecurityState) -> Void) throws {
        guard var next: AdapterSecurityState = state else {
            throw ScriptAdapterFault.storageUnavailable
        }
        body(&next)
        guard next != state || hasUnsavedState else {
            return
        }
        do {
            try configuration.stateStore.save(next)
        } catch {
            Logger.warning("Script adapter security state could not be saved")
            throw ScriptAdapterFault.storageUnavailable
        }
        state = next
        hasUnsavedState = false
    }

    /// 時計が戻された場合に更新が止まらないように、未来の時刻は期限切れとして扱う
    func isExpired(_ date: Date?, interval: TimeInterval) -> Bool {
        guard let date else {
            return true
        }
        let elapsed: TimeInterval = configuration.now().timeIntervalSince(date)
        return elapsed < 0 || elapsed >= interval
    }
}
