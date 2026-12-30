//
//  KeychainCredentialStore.swift
//  Firebolt
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import Foundation
import Mudmouth
import QuantumLeapKeychain

internal struct KeychainCredentialStore: CredentialStore {
    /// 従来のKeychainAccess実装と互換性を保つためのキー名
    internal static let credentialKey: String = "8cfd2cfbf64614c7e9f87286f076fb45a5a36605627e38a633962d524c4abefb"

    private let keychain: any KeychainStoring
    private let usesSimulatorSecrets: Bool

    internal init(
        keychain: any KeychainStoring = SecureKeychain.firebolt,
        usesSimulatorSecrets: Bool = Self.defaultUsesSimulatorSecrets
    ) {
        self.keychain = keychain
        self.usesSimulatorSecrets = usesSimulatorSecrets
    }

    private static var defaultUsesSimulatorSecrets: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    func load() throws -> UserInfo? {
        if usesSimulatorSecrets {
            do {
                return try UserInfo(
                    bulletToken: SecretKeys.bulletToken,
                    gameWebToken: SecretKeys.gameWebToken,
                    version: SecretKeys.xWebViewVer,
                    userAgent: SecretKeys.userAgent
                )
            } catch SPError.Token {
                return nil
            }
        }

        do {
            guard let data: Data = try keychain.data(forKey: Self.credentialKey) else {
                return nil
            }
            return try Self.makeDecoder().decode(UserInfo.self, from: data)
        } catch KeychainError.notFound {
            return nil
        } catch is DecodingError {
            return nil
        } catch SPError.Token {
            return nil
        }
    }

    func save(_ credential: UserInfo) throws {
        let data: Data = try Self.makeEncoder().encode(credential)
        try keychain.set(data, forKey: Self.credentialKey)
    }

    func clear() throws {
        do {
            try keychain.remove(Self.credentialKey)
        } catch KeychainError.notFound {
            return
        }
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder: JSONEncoder = .init()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder: JSONDecoder = .init()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
