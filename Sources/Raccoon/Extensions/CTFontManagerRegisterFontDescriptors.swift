//
//  CTFontManagerRegisterFontDescriptors.swift
//  Raccoon
//
//  Created by tkgstrator on 2023/12/30
//  Copyright © 2023 Magi Corporation. All rights reserved.
//

import CoreText
import Foundation
import os
import QuantumLeapCore

@available(iOS 13.0, *)
@discardableResult
// swiftlint:disable:next attributes
public func CTFontManagerRegisterFontDescriptors(
    _ fontDescriptors: CFArray,
    _ scope: CTFontManagerScope,
    _ enabled: Bool
) async -> Bool {
    await withCheckedContinuation({ continuation in
        let completion: FontRegistrationCompletion = .init(continuation: continuation)
        CTFontManagerRegisterFontDescriptors(fontDescriptors, scope, enabled, { errors, done in
            completion.handle(errorCount: CFArrayGetCount(errors), done: done)
            // `false`を返すと処理が中断されてしまうので、完了するまで継続する
            return true
        })
    })
}

/// Core Textのハンドラは完了までに複数回呼ばれるため、エラーを集計して`done`のときに一度だけ再開する
internal final class FontRegistrationCompletion: Sendable {
    private let continuation: OneShotContinuation<Bool, Never>
    private let hasErrors: OSAllocatedUnfairLock<Bool> = .init(initialState: false)

    init(continuation: CheckedContinuation<Bool, Never>) {
        self.continuation = .init(deinitFallback: { .success(false) })
        self.continuation.install(continuation)
    }

    func handle(errorCount: Int, done: Bool) {
        let encounteredError: Bool = hasErrors.withLock({ hasErrors in
            if errorCount > 0 {
                hasErrors = true
            }
            return hasErrors
        })
        guard done else {
            return
        }
        continuation.resume(returning: !encounteredError)
    }
}
