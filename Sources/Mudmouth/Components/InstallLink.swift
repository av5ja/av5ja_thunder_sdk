//
//  InstallLink.swift
//  Mudmouth
//
//  Created by tkgstrator on 2022/11/26.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
//

#if canImport(UIKit)
import BetterSafariView
import MudmouthCore
import QuantumLeapUI
import SwiftUI

public struct InstallLink: View {
    @StateObject private var manager: CertificateManager = .init()
    @State private var isPresented = false
    @State private var isLongPressed = false
    // swiftlint:disable:next attributes
    @Environment(\.toastCenter) private var inheritedToastCenter
    @StateObject private var localToastCenter: ToastCenter = .init()

    private var toastCenter: ToastCenter {
        inheritedToastCenter ?? localToastCenter
    }

    public init() {}

    public var body: some View {
        Button(action: {
            isPresented.toggle()
        }, label: {
            Text(MudmouthL10n.string("mudmouth.action.install"))
        })
        .safariView(isPresented: $isPresented, content: {
            SafariView(
                url: CertificateManager.installationURL,
                configuration: .init(entersReaderIfAvailable: false, barCollapsingEnabled: true)
            )
        })
        .onAppear(perform: {
            launch()
        })
        .onDisappear(perform: {
            // Safariを全画面で表示した場合も呼ばれるので、その間は証明書を配信し続ける
            if !isPresented {
                manager.shutdown()
            }
        })
        .onLongPressGesture(minimumDuration: 3, perform: {
            isLongPressed.toggle()
        })
        .alert(
            MudmouthL10n.string("mudmouth.warning.title"),
            isPresented: $isLongPressed,
            actions: {
                Button(MudmouthL10n.string("mudmouth.warning.cancel"), role: .cancel, action: {})
                Button(MudmouthL10n.string("mudmouth.warning.ok"), role: .destructive, action: regenerate)
            },
            message: {
                Text(MudmouthL10n.string("mudmouth.warning.regenerate_message"))
            }
        )
        .toastOverlayIfNeeded(localToastCenter)
    }

    private func launch() {
        do {
            let task: Task<Void, Error> = try manager.launch()
            Task(operation: {
                do {
                    try await task.value
                } catch {
                    toastCenter.showError(error)
                }
            })
        } catch {
            toastCenter.showError(error)
        }
    }

    private func regenerate() {
        do {
            try manager.generate()
        } catch {
            toastCenter.showError(error)
            return
        }
        // 配信中の証明書を新しいものに差し替える
        launch()
    }
}

#Preview {
    InstallLink()
}
#endif
