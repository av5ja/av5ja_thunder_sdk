//
//  CertificateManager.swift
//  Mudmouth
//
//  Created by tkgstrator on 2022/11/26.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
//

import Combine
import Foundation
import KeychainAccess
import QuantumLeapLogging

internal class CertificateManager: ObservableObject {
    private let store: any ConfigurationStoring
    private let server: CertificateServer

    /// 読み込み済みのルート証明書
    @Published private(set) var configuration: Configuration?

    init(store: any ConfigurationStoring = Keychain.rootCertificate, server: CertificateServer = .init()) {
        self.store = store
        self.server = server
    }

    deinit {
        server.stop()
    }

    /// ルート証明書を作成して保存する(以前の証明書は無効になる)
    /// - Returns: 証明書
    @discardableResult
    func generate() throws -> Configuration {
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
    func load() throws -> Configuration {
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
    func launch() throws {
        let task: Task<Void, Error> = server.start(pemString: try load().certificate.pemRepresentation)
        Task(operation: {
            do {
                try await task.value
            } catch {
                Logger.error(error.localizedDescription)
            }
        })
    }

    /// 証明書をインストールするためのサーバーを停止する
    func shutdown() {
        server.stop()
    }
}
