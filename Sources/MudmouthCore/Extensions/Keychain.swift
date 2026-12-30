//
//  Keychain.swift
//  MudmouthCore
//
//  Created by tkgstrator on 2022/11/26.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
//

import Foundation
import os
import QuantumLeapKeychain
import Security

/// ルート証明書の保存先
internal protocol ConfigurationStoring: Sendable {
    /// - Returns: 保存されていない場合だけ`nil`
    /// - Throws: 保存の有無を確認できない、または保存された値が壊れている場合
    func loadConfiguration() throws -> Configuration?
    func saveConfiguration(_ configuration: Configuration) throws
    func removeConfiguration() throws
}

/// 移行元のKeychainからデータを読み取り、移行後に削除するための最小インターフェース
internal protocol LegacyKeychainSource: Sendable {
    func data(forKey key: String) throws -> Data?
    func remove(_ key: String) throws
}

/// `KeychainStoring`を移行元として扱うためのアダプター
private struct KeychainLegacySource: LegacyKeychainSource {
    let store: any KeychainStoring

    func data(forKey key: String) throws -> Data? {
        try store.data(forKey: key)
    }

    func remove(_ key: String) throws {
        try store.remove(key)
    }
}

/// 旧バージョン(`KeychainAccess`)が`kSecClassInternetPassword`で保存していた証明書の移行元
internal struct LegacyInternetPasswordStore: LegacyKeychainSource {
    let server: String
    let synchronizable: Bool

    func data(forKey key: String) throws -> Data? {
        var query: [String: Any] = selector(forKey: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status: OSStatus = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainError(status: status)
        }
        guard let data: Data = result as? Data else {
            throw KeychainError.unexpectedResultType
        }
        return data
    }

    func remove(_ key: String) throws {
        let status: OSStatus = SecItemDelete(selector(forKey: key) as CFDictionary)
        if status != errSecItemNotFound, status != errSecSuccess {
            throw KeychainError(status: status)
        }
    }

    func selector(forKey key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassInternetPassword,
            kSecAttrServer as String: server,
            kSecAttrProtocol as String: kSecAttrProtocolHTTPS,
            kSecAttrAuthenticationType as String: kSecAttrAuthenticationTypeDefault,
            kSecAttrAccount as String: key,
            kSecAttrSynchronizable as String: synchronizable,
        ]
    }
}

/// ルート証明書を端末限定のKeychainに保存し、旧形式やiCloud同期済みの項目から移行するストア
internal struct CertificateKeychainStore: ConfigurationStoring, Sendable {
    static let service: String = "api.lp1.av5ja.srv.nintendo.net"
    static let identifier: String = "63f95c5142c5a0bb7ceb137c4663001e01f4fffc4656f50dc033d82d8d4e0cc8"

    /// ルート証明書の秘密鍵を含むので、iCloudにもバックアップにも含めない
    static let rootCertificate: Self = .init(
        primary: SecureKeychain(
            service: service,
            accessibility: .afterFirstUnlockThisDeviceOnly,
            synchronizable: false
        ),
        legacySources: [
            LegacyInternetPasswordStore(server: service, synchronizable: false),
            KeychainLegacySource(
                store: SecureKeychain(
                    service: service,
                    accessibility: .afterFirstUnlockThisDeviceOnly,
                    synchronizable: true
                )
            ),
            LegacyInternetPasswordStore(server: service, synchronizable: true),
        ]
    )

    private let primary: any KeychainStoring
    private let legacySources: [any LegacyKeychainSource]
    private let legacyCleanupCompleted: OSAllocatedUnfairLock<Bool> = .init(initialState: false)

    init(
        primary: any KeychainStoring,
        synchronized: (any KeychainStoring)? = nil
    ) {
        self.primary = primary
        legacySources = synchronized.map { [KeychainLegacySource(store: $0)] } ?? []
    }

    init(
        primary: any KeychainStoring,
        legacySources: [any LegacyKeychainSource]
    ) {
        self.primary = primary
        self.legacySources = legacySources
    }

    func loadConfiguration() throws -> Configuration? {
        // `data(forKey:)`は`errSecItemNotFound`のときだけ`nil`を返し、ロック時などは`KeychainError`を投げる
        if let data: Data = try primary.data(forKey: Self.identifier) {
            let configuration: Configuration = try JSONDecoder().decode(Configuration.self, from: data)
            cleanupLegacySourcesBestEffort()
            return configuration
        }
        return try migrateLegacyConfiguration()
    }

    func saveConfiguration(_ configuration: Configuration) throws {
        let data: Data = try JSONEncoder().encode(configuration)
        try primary.set(data, forKey: Self.identifier)
        for source: any LegacyKeychainSource in legacySources {
            try source.remove(Self.identifier)
        }
    }

    func removeConfiguration() throws {
        try primary.remove(Self.identifier)
        for source: any LegacyKeychainSource in legacySources {
            try source.remove(Self.identifier)
        }
    }

    /// 以前の移行や保存で削除し損ねた旧保存先のコピーをベストエフォートで削除する
    @discardableResult
    private func cleanupLegacySourcesBestEffort() -> Bool {
        if legacyCleanupCompleted.withLock({ $0 }) {
            return true
        }
        var allRemoved = true
        for source: any LegacyKeychainSource in legacySources {
            do {
                try source.remove(Self.identifier)
            } catch {
                allRemoved = false
            }
        }
        if allRemoved {
            legacyCleanupCompleted.withLock { $0 = true }
        }
        return allRemoved
    }

    /// 旧形式またはiCloudに保存されていた証明書をこの端末だけの保存先に移す
    private func migrateLegacyConfiguration() throws -> Configuration? {
        for source: any LegacyKeychainSource in legacySources {
            guard let data: Data = try source.data(forKey: Self.identifier)
            else {
                continue
            }
            let configuration: Configuration = try JSONDecoder().decode(Configuration.self, from: data)
            // 端末側への保存が成功してから移行元を削除する
            try primary.set(data, forKey: Self.identifier)
            cleanupLegacySourcesBestEffort()
            return configuration
        }
        return nil
    }
}
