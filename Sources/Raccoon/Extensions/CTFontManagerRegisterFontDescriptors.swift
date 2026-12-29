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
    private struct State {
        var continuation: CheckedContinuation<Bool, Never>?
        var hasErrors: Bool = false
    }
    
    private let state: OSAllocatedUnfairLock<State>
    
    init(continuation: CheckedContinuation<Bool, Never>) {
        state = .init(initialState: .init(continuation: continuation))
    }
    
    func handle(errorCount: Int, done: Bool) {
        let finished: State? = state.withLock({ state in
            state.hasErrors = state.hasErrors || errorCount > 0
            guard done else {
                return nil
            }
            defer { state.continuation = nil }
            return state
        })
        // ロックの外で再開する
        if let finished {
            finished.continuation?.resume(returning: !finished.hasErrors)
        }
    }
}
