//
//  ToastCenter.swift
//  Mudmouth
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import Foundation
import QuantumLeapUI
import SwiftUI
import Thunder

extension ToastCenter {
    func showError(_ error: any Error) {
        if error is CancellationError {
            return
        }
        show("\(LocalizedType.ErrorError.description): \(error.localizedDescription)", style: .error)
    }
}

extension View {
    /// 上位のViewがトーストを表示しない場合だけ`center`のトーストを表示する
    func toastOverlayIfNeeded(_ center: ToastCenter) -> some View {
        modifier(FallbackToastOverlayModifier(center: center))
    }
}

private struct FallbackToastOverlayModifier: ViewModifier {
    // swiftlint:disable:next attributes
    @Environment(\.toastCenter) private var inheritedToastCenter
    let center: ToastCenter

    func body(content: Content) -> some View {
        if inheritedToastCenter == nil {
            content.toastOverlay(center)
        } else {
            content
        }
    }
}
