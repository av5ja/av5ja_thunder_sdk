//
//  Connect.swift
//  Mudmouth
//
//  Created by tkgstrator on 2022/11/26.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
//

import NetworkExtension
import QuantumLeapLogging
import QuantumLeapUI
import SwiftUI

public struct Connect: View {
    @StateObject private var manager: RequestManager = .init()
    @State private var status: NEVPNStatus = .invalid
    // swiftlint:disable:next attributes
    @Environment(\.scenePhase) private var scenePhase
    // swiftlint:disable:next attributes
    @Environment(\.toastCenter) private var inheritedToastCenter
    @StateObject private var localToastCenter: ToastCenter = .init()

    private var toastCenter: ToastCenter {
        inheritedToastCenter ?? localToastCenter
    }
    
    public init() {}

    public var body: some View {
        Button(action: {
            Task(priority: .background, operation: {
                do {
                    switch status {
                    case .invalid, .disconnected:
                        try await manager.startVPNTunnel()
                    case .connecting, .disconnecting, .reasserting:
                        break
                    case .connected:
                        try await manager.stopVPNTunnel()
                    @unknown default:
                        Logger.error("Unknown value: \(status)")
                    }
                } catch {
                    toastCenter.showError(error)
                }
            })
        }, label: {
            Text(status.action)
        })
        .disabled(status.isProcessing)
        .onReceive(NotificationCenter.default.publisher(for: .NEVPNStatusDidChange), perform: { newValue in
            // VPNの接続が変わったときにステータスを変更する
            if let object: NETunnelProviderSession = newValue.object as? NETunnelProviderSession {
                status = object.status
            }
        })
        .toastOverlayIfNeeded(localToastCenter)
    }
}

#Preview {
    Connect()
}
