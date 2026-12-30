//
//  CertificateManager.swift
//  MudmouthCore
//
//  Created by tkgstrator on 2022/11/26.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
//

import Combine
import Foundation
import QuantumLeapKeychain
import QuantumLeapLogging

package final class CertificateManager: ObservableObject {
    /// 証明書をインストールするためのURL
    package static let installationURL: URL = .init(unsafeString: "http://127.0.0.1:\(CertificateServer.defaultPort)")

    private let store: any ConfigurationStoring
    private let server: CertificateServer

    /// 読み込み済みのルート証明書
    @Published private(set) var configuration: Configuration?

    package convenience init() {
        self.init(store: CertificateKeychainStore.rootCertificate)
    }

    convenience init(
        keychain: any KeychainStoring,
        synchronizedKeychain: (any KeychainStoring)? = nil,
        server: CertificateServer = .init()
    ) {
        self.init(
            store: CertificateKeychainStore(primary: keychain, synchronized: synchronizedKeychain),
            server: server
        )
    }

    init(store: any ConfigurationStoring, server: CertificateServer = .init()) {
        self.store = store
        self.server = server
    }

    deinit {
        server.stop()
    }

    /// ルート証明書を作成して保存する(以前の証明書は無効になる)
    /// - Returns: 証明書
    @discardableResult
    package func generate() throws -> Configuration {
        let configuration: Configuration = .default
        try store.saveConfiguration(configuration)
        self.configuration = configuration
        return configuration
    }

    /// 証明書を読み込み、保存されていなければ作成する
    ///
    /// 端末のロックなどで読み込めなかった場合は、信頼済みの証明書を上書きしないようにエラーを返す
    /// - Returns: 証明書
    @discardableResult
    package func load() throws -> Configuration {
        if let configuration: Configuration = configuration {
            return configuration
        }
        guard let configuration: Configuration = try store.loadConfiguration()
        else {
            return try generate()
        }
        self.configuration = configuration
        return configuration
    }

    func removeAll() throws {
        try store.removeConfiguration()
        configuration = nil
    }

    /// 証明書をインストールするためのサーバーを起動する
    ///
    /// 直後に`shutdown()`しても順番が入れ替わらないように、起動の予約はこのメソッドの中で済ませる
    /// - Returns: 起動の結果。ポートを確保できなかった場合は`MMError.ServerUnavailable`になる
    /// - Throws: 証明書を読み込めなかった場合
    package func launch() throws -> Task<Void, Error> {
        let task: Task<Void, Error> = try server.start(pemString: load().certificate.pemRepresentation)
        return Task(operation: {
            do {
                try await task.value
            } catch {
                Logger.error("\(error)")
                throw MMError.ServerUnavailable
            }
        })
    }

    /// 証明書をインストールするためのサーバーを停止する
    package func shutdown() {
        server.stop()
    }
}
