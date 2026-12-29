//
//  Keychain.swift
//  MudmouthCore
//
//  Created by tkgstrator on 2022/11/26.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
//

import Foundation
import KeychainAccess

/// ルート証明書の保存先
internal protocol ConfigurationStoring {
    /// - Returns: 保存されていない場合だけ`nil`
    /// - Throws: 保存の有無を確認できない、または保存された値が壊れている場合
    func loadConfiguration() throws -> Configuration?
    func saveConfiguration(_ configuration: Configuration) throws
    func removeConfiguration() throws
}

extension Keychain {
    /// ルート証明書の秘密鍵を含むので、iCloudにもバックアップにも含めない
    static let rootCertificate: Keychain = {
        let serverURL: URL = .init(unsafeString: "https://api.lp1.av5ja.srv.nintendo.net")
        return .init(server: serverURL, protocolType: .https)
            .synchronizable(false)
            .accessibility(.afterFirstUnlockThisDeviceOnly)
    }()

    private static let identifier: String = "63f95c5142c5a0bb7ceb137c4663001e01f4fffc4656f50dc033d82d8d4e0cc8"
}

// KeychainAccessの`ignoringAttributeSynchronizable`は既定で`true`なので、
// iCloud側の項目と混同しないように必ず`false`を指定する
extension Keychain: ConfigurationStoring {
    func loadConfiguration() throws -> Configuration? {
        // `getData`は`errSecItemNotFound`のときだけ`nil`を返し、それ以外の失敗はエラーになる
        if let data: Data = try getData(Self.identifier, ignoringAttributeSynchronizable: false) {
            return try JSONDecoder().decode(Configuration.self, from: data)
        }
        return try migrateSynchronizedConfiguration()
    }

    func saveConfiguration(_ configuration: Configuration) throws {
        let data: Data = try JSONEncoder().encode(configuration)
        // 両方に存在すると更新が重複エラーになるので、先にiCloud側を削除する
        try synchronizable(true).remove(Self.identifier, ignoringAttributeSynchronizable: false)
        try set(data, key: Self.identifier, ignoringAttributeSynchronizable: false)
    }

    func removeConfiguration() throws {
        try remove(Self.identifier, ignoringAttributeSynchronizable: true)
    }

    /// 以前のバージョンがiCloudに保存した証明書をこの端末だけの保存先に移す
    private func migrateSynchronizedConfiguration() throws -> Configuration? {
        let synchronized: Keychain = synchronizable(true)
        guard let data: Data = try synchronized.getData(Self.identifier, ignoringAttributeSynchronizable: false)
        else {
            return nil
        }
        let configuration: Configuration = try JSONDecoder().decode(Configuration.self, from: data)
        // 端末側への保存が成功してからiCloud側を削除する
        try set(data, key: Self.identifier, ignoringAttributeSynchronizable: false)
        try synchronized.remove(Self.identifier, ignoringAttributeSynchronizable: false)
        return configuration
    }
}
