//
//  ThunderEndpoint.swift
//  Thunder
//
//  Created by tkgstrator on 2026/12/30.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import Foundation
import os

/// Centralized, thread-safe endpoint configuration for API and Stats hosts across ThunderSDK.
public enum ThunderEndpoint: Sendable {
    private struct Storage: Sendable {
        var apiBaseURL: URL?
        var statsURL: URL?
    }

    internal static let apiBaseURLInfoKey = "THUNDER_API_BASE_URL"
    internal static let statsURLInfoKey = "THUNDER_STATS_URL"

    /// Default API base URL (`https://api.splatnet3.com`).
    public static let defaultAPIBaseURL: URL = makeDefaultURL("https://api.splatnet3.com")

    /// Default Stats web URL (`https://stats.splatnet3.com`).
    public static let defaultStatsURL: URL = makeDefaultURL("https://stats.splatnet3.com")

    private static let storage: OSAllocatedUnfairLock<Storage> = .init(initialState: .init())

    /// Active API base URL resolved from runtime override, `Info.plist`, or `defaultAPIBaseURL`.
    public static var apiBaseURL: URL {
        resolveAPIBaseURL(bundle: .main)
    }

    /// Active Stats URL resolved from runtime override, `Info.plist`, or `defaultStatsURL`.
    public static var statsURL: URL {
        resolveStatsURL(bundle: .main)
    }

    /// Configures runtime endpoint overrides. Passing `nil` leaves the corresponding override unchanged.
    public static func configure(apiBaseURL: URL? = nil, statsURL: URL? = nil) {
        storage.withLock { state in
            if let apiBaseURL {
                state.apiBaseURL = apiBaseURL
            }
            if let statsURL {
                state.statsURL = statsURL
            }
        }
    }

    /// Clears all runtime overrides so endpoints fall back to `Info.plist` or default URLs.
    public static func reset() {
        storage.withLock { state in
            state.apiBaseURL = nil
            state.statsURL = nil
        }
    }

    internal static func resolveAPIBaseURL(bundle: Bundle) -> URL {
        if let override = storage.withLock(\.apiBaseURL) {
            return override
        }
        return bundleURL(forInfoDictionaryKey: apiBaseURLInfoKey, bundle: bundle) ?? defaultAPIBaseURL
    }

    internal static func resolveStatsURL(bundle: Bundle) -> URL {
        if let override = storage.withLock(\.statsURL) {
            return override
        }
        return bundleURL(forInfoDictionaryKey: statsURLInfoKey, bundle: bundle) ?? defaultStatsURL
    }

    internal static func validatedHTTPURL(from rawValue: String) -> URL? {
        let trimmed: String = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = components.host,
              !host.isEmpty,
              let url = components.url
        else {
            return nil
        }
        return url
    }

    private static func bundleURL(forInfoDictionaryKey key: String, bundle: Bundle) -> URL? {
        guard let rawValue = bundle.object(forInfoDictionaryKey: key) as? String else {
            return nil
        }
        return validatedHTTPURL(from: rawValue)
    }

    private static func makeDefaultURL(_ string: String) -> URL {
        guard let url = URL(string: string) else {
            preconditionFailure("Invalid default ThunderEndpoint URL: \(string)")
        }
        return url
    }
}
