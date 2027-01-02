//
//  RequestManager.swift
//  Mudmouth
//
//  Created by tkgstrator on 2022/11/26.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
//

import Combine
import Foundation
import MudmouthCore
import NetworkExtension
import UserNotifications
#if canImport(UIKit)
import UIKit
#endif

public enum MudmouthTunnel {
    /// Starts the Mudmouth VPN tunnel and opens SplatNet 3 in the Nintendo Switch App.
    @MainActor
    public static func startAndOpenSwitchApp() async throws {
        try await RequestManager().startVPNTunnel()
    }
}

internal final class RequestManager: ObservableObject {
    @MainActor private static var activeVPNStartCount: Int = 0
    @MainActor private static var lastVPNStartTime: ContinuousClock.Instant?
    @MainActor internal static var isStartingVPN: Bool { activeVPNStartCount > 0 }

    private let certificateManager: CertificateManager = .init()
    // swiftlint:disable:next force_unwrapping
    private let bundleIdentifier: String = "\(Bundle.main.bundleIdentifier!).packetTunnel"

    @MainActor
    func saveToPreferences() async throws {
        let granted: Bool = try await requestAuthorization()
        if !granted {
            throw MMError.NotGranted
        }
        let manager: NETunnelProviderManager = .init()
        manager.localizedDescription = "@Salmonia3JP"
        let proto: NETunnelProviderProtocol = .init()
        proto.providerBundleIdentifier = bundleIdentifier
        proto.serverAddress = "Salmonia3"
        manager.protocolConfiguration = proto
        manager.isEnabled = true
        // 被っているものがあればコピーしない
        let managers: [NETunnelProviderManager] = try await NETunnelProviderManager.loadAllFromPreferences()
        if !managers.contains(where: { $0.protocolConfiguration?.serverAddress == "Salmonia3" }) {
            try await manager.saveToPreferences()
        }
    }

    @MainActor
    func loadAllFromPreferences() async throws -> NETunnelProviderManager? {
        try await NETunnelProviderManager.loadAllFromPreferences().first
    }

    /// VPNサーバー起動
    @MainActor
    func startVPNTunnel() async throws {
        let now: ContinuousClock.Instant = .now
        if let lastStart: ContinuousClock.Instant = Self.lastVPNStartTime,
           lastStart.duration(to: now) < .seconds(3) {
            return
        }
        Self.activeVPNStartCount += 1
        defer { Self.activeVPNStartCount = max(0, Self.activeVPNStartCount - 1) }
        let provider: NETunnelProviderManager
        if let existing: NETunnelProviderManager = try await loadAllFromPreferences() {
            provider = existing
        } else {
            try await saveToPreferences()
            guard let created: NETunnelProviderManager = try await loadAllFromPreferences()
            else {
                throw MMError.NotFound
            }
            #if canImport(UIKit)
            await waitUntilActiveIfNeeded()
            #endif
            provider = created
        }
        let encoder: JSONEncoder = .init()
        if !provider.isEnabled {
            provider.isEnabled = true
            try await provider.saveToPreferences()
            try await provider.loadFromPreferences()
        }
        // VPN側にはルート証明書の秘密鍵を渡さず、署名したサーバー証明書だけを渡す
        let data: Data = try encoder.encode(certificateManager.load().generate())
        try provider.connection.startVPNTunnel(options: [
            NEVPNConnectionStartOptionPassword: data as NSObject,
        ])
        Self.lastVPNStartTime = .now
        #if canImport(UIKit)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        if let url: URL = .init(string: "com.nintendo.znca://znca/game/4834290508791808") {
            await UIApplication.shared.open(url)
        }
        #endif
    }

    #if canImport(UIKit)
    @MainActor
    private func waitUntilActiveIfNeeded(timeout: Duration = .seconds(2)) async {
        guard UIApplication.shared.applicationState != .active else {
            return
        }
        let notifications: AsyncStream<Void> = .init { continuation in
            let observer: any NSObjectProtocol = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main,
                using: { _ in
                    continuation.yield()
                    continuation.finish()
                }
            )
            continuation.onTermination = { _ in
                NotificationCenter.default.removeObserver(observer)
            }
        }
        guard UIApplication.shared.applicationState != .active else {
            return
        }
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for await _ in notifications {
                    return
                }
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
            }
            await group.next()
            group.cancelAll()
        }
    }
    #endif

    /// VPNサーバー停止
    @MainActor
    func stopVPNTunnel() async throws {
        guard let provider: NETunnelProviderManager = try await loadAllFromPreferences()
        else {
            throw MMError.NotFound
        }
        provider.connection.stopVPNTunnel()
        #if canImport(UIKit)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        #endif
    }

    private func requestAuthorization() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
    }
}
