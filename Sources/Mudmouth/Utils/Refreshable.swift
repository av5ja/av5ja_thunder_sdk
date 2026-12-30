//
//  Refreshable.swift
//  Mudmouth
//
//  Created by tkgstrator on 2021/11/20.
//  Copyright © 2021 Magi, Corporation. All rights reserved.
//

import Foundation
import MudmouthCore
import QuantumLeapLogging
import QuantumLeapUI
import SwiftUI

private struct ScenePhaseObserverModifier: ViewModifier {
    // swiftlint:disable:next attributes
    @Environment(\.toastCenter) private var inheritedToastCenter
    @StateObject private var localToastCenter: ToastCenter = .init()
    let scenePhase: ScenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase, perform: { newValue in
                if newValue == .active, !RequestManager.isStartingVPN {
                    stopVPNTunnel()
                }
            })
            .toastOverlayIfNeeded(localToastCenter)
    }

    private func stopVPNTunnel() {
        let toastCenter: ToastCenter = inheritedToastCenter ?? localToastCenter
        Task(operation: {
            do {
                try await RequestManager().stopVPNTunnel()
            } catch MMError.NotFound {
                // VPNを設定していないユーザーが画面を開くたびに通るので、エラーとして表示しない
                Logger.debug("VPN configuration is not found")
            } catch {
                toastCenter.showError(error)
            }
        })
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
                await toastCenter.show(MudmouthL10n.string("mudmouth.toast.success"), style: .success)
            } catch let error as SPError where error == .Unauthorized {
                await startVPNTunnel(toastCenter: toastCenter)
            } catch {
                await toastCenter.showError(error)
            }
        }
        content
            .refreshable(action: perform)
            .toastOverlayIfNeeded(localToastCenter)
    }

    /// トークンを取得し直すためにVPNを起動する
    @MainActor
    private func startVPNTunnel(toastCenter: ToastCenter) async {
        do {
            try await RequestManager().startVPNTunnel()
        } catch {
            toastCenter.showError(error)
        }
    }
}

@MainActor
public extension View {
    /// アプリに戻ったときにVPNを停止する
    ///
    /// 停止できなかった場合は`refreshable(action:)`と同じ方法でトーストを表示する
    func addScenePhaseObserver(_ scene: ScenePhase) -> some View {
        modifier(ScenePhaseObserverModifier(scenePhase: scene))
    }

    /// 引っ張って更新の結果をトーストで表示する
    ///
    /// 上位のViewに`.toastOverlay(_:edge:)`があればそれを利用し、なければこのView上に表示する
    func refreshable(action: @escaping @Sendable () async throws -> Void) -> some View {
        modifier(ThrowingRefreshModifier(action: action))
    }
}
