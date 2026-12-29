//
//  KeychainCredentialStore.swift
//  Firebolt
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import Foundation
import KeychainAccess
import Mudmouth

internal struct KeychainCredentialStore: CredentialStore {
    func load() throws -> UserInfo? {
        do {
            return try Keychain().get()
        } catch is DecodingError {
            return nil
        } catch SPError.Token {
            return nil
        }
    }

    func save(_ credential: UserInfo) throws {
        try Keychain().set(credential)
    }

    func clear() throws {
        try Keychain().set(nil)
    }
}
