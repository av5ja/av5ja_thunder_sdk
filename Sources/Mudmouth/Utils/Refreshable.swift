//
//  Refreshable.swift
//  Mudmouth
//
//  Created by tkgstrator on 2021/11/20.
//  Copyright © 2021 Magi, Corporation. All rights reserved.
//

import Foundation
import QuantumLeapUI
import SwiftUI

public extension View {
    @MainActor
    @ViewBuilder
    func addScenePhaseObserver(_ scene: ScenePhase) -> some View {
        onChange(of: scene, perform: { newValue in
            switch newValue {
            case .active:
                let manager: RequestManager = .init()
                Task(priority: .background, operation: {
                    try await manager.stopVPNTunnel()
                })
            default:
                break
            }
        })
    }
    
    /// 引っ張って更新の結果をトーストで表示する
    ///
    /// 上位のViewに`.toastOverlay(_:edge:)`があればそれを利用し、なければこのView上に表示する
    @MainActor
    func refreshable(action: @escaping @Sendable () async throws -> Void) -> some View {
        modifier(ThrowingRefreshModifier(action: action))
    }
}

private struct ThrowingRefreshModifier: ViewModifier {
    // swiftlint:disable:next attributes
    @Environment(\.toastCenter) private var inheritedToastCenter
    @StateObject private var localToastCenter: ToastCenter = .init()
    let action: @Sendable () async throws -> Void

    func body(content: Content) -> some View {
        let toastCenter: ToastCenter = inheritedToastCenter ?? localToastCenter
        let perform: @Sendable () async -> Void = { [action] in
            do {
                try await action()
                await toastCenter.show("Success", style: .success)
            } catch let error as SPError where error == .Unauthorized {
                let manager: RequestManager = .init()
                try? await manager.startVPNTunnel()
            } catch {
                await toastCenter.showError(error)
            }
        }
        content
            .refreshable(action: perform)
            .toastOverlayIfNeeded(localToastCenter)
    }
}
