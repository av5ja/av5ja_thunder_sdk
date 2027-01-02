//
//  ScriptAdapterConfiguration.swift
//  Firebolt
//
//  Created by tkgstrator on 2027/01/02.
//  Copyright © 2027 Magi, Corporation. All rights reserved.
//

import Foundation
import QuantumLeapKeychain
import Thunder

internal extension ScriptAdapterStore {
    struct Configuration: Sendable {
        static var defaultCacheDirectory: URL {
            .applicationSupportDirectory.appendingPathComponent("Firebolt/ScriptAdapterCache", isDirectory: true)
        }

        let cacheDirectory: URL
        let metadataDirectory: URL
        let stateStore: any AdapterSecurityStateStore
        var manifestURL: @Sendable () -> URL = { ThunderEndpoint.adapterManifestURL }
        var pinnedKeys: [PinnedKey] = PinnedKey.production
        var remoteUpdatesEnabled: Bool = true
        var sdkVersion: String = Firebolt.sdkVersion
        var keyEpoch: Int = Firebolt.adapterKeyEpoch
        var fetcher: BoundedBytesFetcher = .init()
        var resources: ScriptAdapterResources = .bundled
        var tracker: AbandonedExecutorTracker = .shared
        var now: @Sendable () -> Date = { .init() }

        /// - Parameter stateStore: 省略した場合はKeychainに保存する
        init(cacheDirectory: URL = Self.defaultCacheDirectory, stateStore: (any AdapterSecurityStateStore)? = nil) {
            self.cacheDirectory = cacheDirectory
            metadataDirectory = cacheDirectory.deletingLastPathComponent().appendingPathComponent("ScriptAdapterMeta", isDirectory: true)
            self.stateStore = stateStore ?? KeychainSecurityStateStore(
                keychain: SecureKeychain.firebolt,
                fallback: FileSecurityStateStore(directory: metadataDirectory)
            )
        }
    }
}
