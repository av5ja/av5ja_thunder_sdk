//
//  ProxyHandler.swift
//  MudmouthCore
//
//  Created by tkgstrator on 2022/11/26.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
//

import DequeModule
import Foundation
import NIOCore
import NIOHTTP1
import QuantumLeapLogging

internal final class ProxyHandler: ChannelDuplexHandler {
    typealias InboundIn = HTTPServerRequestPart
    typealias InboundOut = HTTPClientRequestPart
    typealias OutboundIn = HTTPClientResponsePart
    typealias OutboundOut = HTTPServerResponsePart

    private let url: URL = .init(unsafeString: "https://api.lp1.av5ja.srv.nintendo.net/api/bullet_tokens")
    /// レスポンスを待っているリクエスト(対象外のリクエストは`nil`)
    ///
    /// 対象外も数えることで、別のリクエストのレスポンスを取り違えないようにする
    private var requests: Deque<HTTP.Request?> = []
    private let onCapture: (HTTP.Request) -> Void

    init(onCapture: @escaping (HTTP.Request) -> Void = ProxyHandler.notify) {
        self.onCapture = onCapture
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let httpData = unwrapInboundIn(data)
        switch httpData {
        case let .head(head):
            requests.append(head.uri == url.path ? .init(head: head) : nil)
            context.fireChannelRead(wrapInboundOut(.head(head)))
        case let .body(body):
            context.fireChannelRead(wrapInboundOut(.body(.byteBuffer(body))))
        case .end:
            context.fireChannelRead(wrapInboundOut(.end(nil)))
        }
    }

    func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
        let httpData = unwrapOutboundIn(data)
        switch httpData {
        case let .head(head):
            context.write(wrapOutboundOut(.head(head)), promise: promise)
        case let .body(body):
            if case let request?? = requests.first {
                request.add(body)
            }
            context.write(wrapOutboundOut(.body(.byteBuffer(body))), promise: promise)
        case .end:
            if case let request?? = requests.popFirst() {
                capture(request)
            }
            context.write(wrapOutboundOut(.end(nil)), promise: promise)
        }
    }

    func channelInactive(context: ChannelHandlerContext) {
        // 受信途中のレスポンスは破棄する。取得済みのトークンの通知は切断後も続ける
        requests.removeAll()
        // GlueHandlerが接続先のチャネルを閉じられるように必ず伝播させる
        context.fireChannelInactive()
    }

    private func capture(_ request: HTTP.Request) {
        if request.isOverflowed {
            Logger.error("Response body exceeded \(HTTP.maxBodyBytes) bytes")
            return
        }
        onCapture(request)
    }

    private static func notify(_ request: HTTP.Request) {
        Task(priority: .background, operation: {
            do {
                try await NotificationHandler().requestNotification(request: request)
            } catch {
                Logger.error(error.localizedDescription)
            }
        })
    }
}
