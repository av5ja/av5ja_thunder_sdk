//
//  ScriptAdapterSupport.swift
//  Firebolt
//
//  Created by tkgstrator on 2027/01/02.
//  Copyright © 2027 Magi, Corporation. All rights reserved.
//

import Foundation
import os
import QuantumLeapKeychain
import QuantumLeapLogging
import Security
import Thunder

/// バックアップ対象外で、初回ロック解除後から読み書きできるファイル
internal enum AdapterFile {
    static func write(_ data: Data, to url: URL) throws {
        var directory: URL = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try excludeFromBackup(&directory)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
        // アトミックな置き換えで属性が失われるので、書き込むたびに設定する
        var url: URL = url
        try excludeFromBackup(&url)
    }

    /// ファイルが存在しない場合だけ`nil`を返す
    static func read(_ url: URL, maximumBytes: Int) throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        let handle: FileHandle = try .init(forReadingFrom: url)
        defer { try? handle.close() }
        let data: Data = try handle.read(upToCount: maximumBytes + 1) ?? Data()
        guard data.count <= maximumBytes else {
            throw ScriptAdapterFault.payloadTooLarge
        }
        return data
    }

    private static func excludeFromBackup(_ url: inout URL) throws {
        var values: URLResourceValues = .init()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
}

/// スクリプトのキャッシュとは独立して保存する。キャッシュを削除しても失われない
internal struct AdapterSecurityState: Codable, Sendable, Equatable {
    var keyEpoch: Int
    /// `keyEpoch`の中で受け入れた最大のバージョン。これより古いスクリプトは利用しない
    var highestAcceptedVersion: String?
    var quarantinedSHAs: Set<String> = []
    var crashStrikes: [String: Int] = [:]
    var lastCheckedAt: Date?
    var lastForcedRefreshAt: Date?
}

internal protocol AdapterSecurityStateStore: Sendable {
    /// 保存されていない場合だけ`nil`を返す。読み込めない場合はエラーを投げる
    func load() throws -> AdapterSecurityState?
    func save(_ state: AdapterSecurityState) throws
}

internal struct FileSecurityStateStore: AdapterSecurityStateStore {
    let url: URL

    init(directory: URL) {
        url = directory.appendingPathComponent("security-state.json", isDirectory: false)
    }

    func load() throws -> AdapterSecurityState? {
        try AdapterFile.read(url, maximumBytes: 1_048_576).map { try JSONDecoder().decode(AdapterSecurityState.self, from: $0) }
    }

    func save(_ state: AdapterSecurityState) throws {
        try AdapterFile.write(JSONEncoder().encode(state), to: url)
    }
}

/// エンタイトルメントがなくKeychainを利用できない環境でだけ、ファイルに保存する
internal struct KeychainSecurityStateStore: AdapterSecurityStateStore {
    /// `Firebolt.signOut()`で削除される認証情報とは別のキー
    static let key: String = "firebolt.script_adapter.security_state.v1"

    let keychain: any KeychainStoring
    let fallback: FileSecurityStateStore

    func load() throws -> AdapterSecurityState? {
        do {
            return try keychain.data(forKey: Self.key).map { try JSONDecoder().decode(AdapterSecurityState.self, from: $0) }
        } catch KeychainError.notFound {
            return nil
        } catch KeychainError.osStatus(errSecMissingEntitlement) {
            return try fallback.load()
        }
    }

    func save(_ state: AdapterSecurityState) throws {
        do {
            try keychain.set(JSONEncoder().encode(state), forKey: Self.key)
        } catch KeychainError.osStatus(errSecMissingEntitlement) {
            try fallback.save(state)
        }
    }
}

/// 認証情報やCookieを一切送信せず、上限を超えた時点で受信を打ち切る
internal final class BoundedBytesFetcher: Sendable {
    static let maximumManifestBytes: Int = 16_384
    static let maximumScriptBytes: Int = 262_144

    private let session: URLSession
    private let delegate: BoundedBytesDelegate = .init()

    init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        session = .init(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    func fetch(_ url: URL, maximumBytes: Int) async throws -> Data {
        let task: URLSessionDataTask = session.dataTask(with: url)
        let gate: OneShotGate<Data> = .init()
        delegate.register(gate, for: task, maximumBytes: maximumBytes)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                gate.install(continuation)
                task.resume()
            }
        } onCancel: {
            gate.finish(.failure(CancellationError()))
            task.cancel()
        }
    }
}

private final class BoundedBytesDelegate: NSObject, URLSessionDataDelegate, Sendable {
    private struct Transfer {
        let gate: OneShotGate<Data>
        let maximumBytes: Int
        var buffer: Data = .init()
    }

    private let transfers: OSAllocatedUnfairLock<[Int: Transfer]> = .init(initialState: [:])

    func register(_ gate: OneShotGate<Data>, for task: URLSessionTask, maximumBytes: Int) {
        transfers.withLock { $0[task.taskIdentifier] = .init(gate: gate, maximumBytes: maximumBytes) }
    }

    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let maximumBytes: Int = transfers.withLock { $0[dataTask.taskIdentifier]?.maximumBytes } ?? 0
        let isAcceptable: Bool = (response as? HTTPURLResponse)?.statusCode == 200
            && response.mimeType?.lowercased().contains("html") != true
        if !isAcceptable {
            finish(dataTask, with: .failure(ScriptAdapterFault.transportFailed))
        } else if response.expectedContentLength > Int64(maximumBytes) {
            finish(dataTask, with: .failure(ScriptAdapterFault.payloadTooLarge))
        } else {
            completionHandler(.allow)
            return
        }
        completionHandler(.cancel)
    }

    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let isOverflow: Bool = transfers.withLock { transfers in
            guard let transfer: Transfer = transfers[dataTask.taskIdentifier] else {
                return false
            }
            guard transfer.buffer.count + data.count <= transfer.maximumBytes else {
                return true
            }
            transfers[dataTask.taskIdentifier]?.buffer.append(data)
            return false
        }
        if isOverflow {
            dataTask.cancel()
            finish(dataTask, with: .failure(ScriptAdapterFault.payloadTooLarge))
        }
    }

    func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        finish(task, with: error == nil ? nil : .failure(ScriptAdapterFault.transportFailed))
    }

    /// `result`が`nil`の場合は受信したデータで完了する
    private func finish(_ task: URLSessionTask, with result: Result<Data, any Error>?) {
        guard let transfer: Transfer = transfers.withLock({ $0.removeValue(forKey: task.taskIdentifier) }) else {
            return
        }
        transfer.gate.finish(result ?? .success(transfer.buffer))
    }
}
