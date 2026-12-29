//
//  InstallLink.swift
//  Mudmouth
//
//  Created by tkgstrator on 2022/11/26.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
//

#if canImport(UIKit)
import BetterSafariView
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
            Text("Install")
        })
        .safariView(isPresented: $isPresented, content: {
            SafariView(url: .init(unsafeString: "http://127.0.0.1:8888"), configuration: .init(entersReaderIfAvailable: false, barCollapsingEnabled: true))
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
        }, onPressingChanged: { _ in
        })
        .alert("Warning!", isPresented: $isLongPressed, actions: {
            Button(role: .cancel, action: {}, label: {
                Text("Cancel")
            })
            Button(role: .destructive, action: {
                regenerate()
            }, label: {
                Text("OK")
            })
        }, message: {
            Text("Current certificate will become invalid, do you really want to generate a new certificate?")
        })
        .toastOverlayIfNeeded(localToastCenter)
    }

    private func launch() {
        do {
            try manager.launch()
        } catch {
            toastCenter.showError(error)
        }
    }

    private func regenerate() {
        do {
            try manager.generate()
            // 配信中の証明書を新しいものに差し替える
            try manager.launch()
        } catch {
            toastCenter.showError(error)
        }
    }
}

#Preview {
    InstallLink()
}
#endif
