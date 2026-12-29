//
//  ConnectHandler.swift
//  MudmouthCore
//
//  Created by tkgstrator on 2022/11/26.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
//

import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL
import QuantumLeapLogging

internal final class ConnectHandler: ChannelInboundHandler {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart
    typealias Connector = (EventLoop, ConnectAuthority) -> EventLoopFuture<Channel>

    private enum State {
        case idle
        case awaitingEnd(ConnectAuthority)
        case connecting
        case established
        case closed
    }

    /// CONNECTを許可するポート
    static let allowedPort: Int = 443
    /// 接続が完了する前に受信できるデータの最大数
    static let maxPendingReads: Int = 16

    private let allowedHosts: Set<String>
    private let connector: Connector
    private var state: State = .idle
    /// 接続が完了する前に届いたTLSのデータ
    private var pendingReads: [NIOAny] = []

    init(allowedHosts: Set<String>, connector: @escaping Connector) {
        self.allowedHosts = allowedHosts
        self.connector = connector
    }

    /// 接続先とTLSで通信するためのコネクタ
    static func makeTLSConnector(context: NIOSSLContext) -> Connector {
        { eventLoop, authority in
            ClientBootstrap(group: eventLoop)
                .channelInitializer({ channel in
                    channel.eventLoop.makeCompletedFuture(withResultOf: {
                        try channel.pipeline.syncOperations.addHandlers([
                            NIOSSLClientHandler(context: context, serverHostname: authority.host),
                            HTTPRequestEncoder(),
                            ByteToMessageHandler(HTTPResponseDecoder(leftOverBytesStrategy: .forwardBytes)),
                        ])
                    })
                })
                .connect(host: authority.host, port: authority.port)
        }
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch state {
        case .idle:
            guard case .head(let head) = unwrapInboundIn(data)
            else {
                return
            }
            handleHead(context: context, head: head)
        case .awaitingEnd(let authority):
            guard case .end = unwrapInboundIn(data)
            else {
                return
            }
            connect(context: context, authority: authority)
        case .connecting:
            // HTTPRequestDecoderを外した後なので、ここに届くのは復号前のデータ
            guard pendingReads.count < Self.maxPendingReads
            else {
                close(context: context)
                return
            }
            pendingReads.append(data)
        case .established:
            // Forward data to the next channel.
            context.fireChannelRead(data)
        case .closed:
            break
        }
    }

    func channelInactive(context: ChannelHandlerContext) {
        state = .closed
        pendingReads.removeAll()
        context.fireChannelInactive()
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        switch state {
        case .idle:
            // HTTPとして解釈できないリクエスト(ポートのないCONNECTなど)
            Logger.error(error.localizedDescription)
            reject(context: context, status: .badRequest)
        case .awaitingEnd, .connecting, .closed:
            Logger.error(error.localizedDescription)
            close(context: context)
        case .established:
            context.fireErrorCaught(error)
        }
    }

    private func handleHead(context: ChannelHandlerContext, head: HTTPRequestHead) {
        guard head.method == .CONNECT
        else {
            reject(context: context, status: .methodNotAllowed)
            return
        }
        guard let authority: ConnectAuthority = .init(head.uri)
        else {
            reject(context: context, status: .badRequest)
            return
        }
        guard authority.port == Self.allowedPort, allowedHosts.contains(authority.host)
        else {
            reject(context: context, status: .forbidden)
            return
        }
        state = .awaitingEnd(authority)
    }

    private func connect(context: ChannelHandlerContext, authority: ConnectAuthority) {
        state = .connecting
        let pipeline: ChannelPipeline = context.pipeline
        // Upgrade to TLS server.
        pipeline.context(handlerType: ByteToMessageHandler<HTTPRequestDecoder>.self)
            .flatMap({ pipeline.removeHandler(context: $0) })
            .whenSuccess({
                // デコーダに残っていたデータは`channelReadComplete`なしで届くので、ここで補う
                if case .established = self.state {
                    context.fireChannelReadComplete()
                }
            })
        connector(context.eventLoop, authority)
            .hop(to: context.eventLoop)
            .whenComplete({ result in
                switch result {
                case .success(let client):
                    self.establish(context: context, client: client)
                case .failure(let failure):
                    Logger.error(failure.localizedDescription)
                    guard case .connecting = self.state
                    else {
                        return
                    }
                    self.reject(context: context, status: .badGateway)
                }
            })
    }

    private func establish(context: ChannelHandlerContext, client: Channel) {
        guard case .connecting = state
        else {
            // 接続を待つ間に切断された
            client.close(promise: nil)
            return
        }
        // Send 200 to downstream.
        // Content-Lengthがないとエンコーダがチャンク形式のヘッダーを付けてしまう
        writeResponse(context: context, status: .ok, headers: [("Content-Length", "0")], promise: nil)
        let pipeline: ChannelPipeline = context.pipeline
        let (localGlue, remoteGlue) = GlueHandler.matchedPair()
        pipeline.context(handlerType: HTTPResponseEncoder.self)
            .flatMap({ pipeline.removeHandler(context: $0) })
            .flatMap({ pipeline.addHandler(localGlue) })
            .flatMap({ client.pipeline.addHandler(remoteGlue) })
            .whenComplete({ result in
                switch result {
                case .success:
                    self.forwardPendingReads(context: context, client: client)
                case .failure(let failure):
                    Logger.error(failure.localizedDescription)
                    client.close(promise: nil)
                    self.close(context: context)
                }
            })
    }

    private func forwardPendingReads(context: ChannelHandlerContext, client: Channel) {
        guard case .connecting = state
        else {
            client.close(promise: nil)
            return
        }
        state = .established
        guard !pendingReads.isEmpty
        else {
            return
        }
        let reads: [NIOAny] = pendingReads
        pendingReads.removeAll()
        reads.forEach({ context.fireChannelRead($0) })
        context.fireChannelReadComplete()
    }

    /// エラーを返して切断する
    private func reject(context: ChannelHandlerContext, status: HTTPResponseStatus) {
        state = .closed
        pendingReads.removeAll()
        let promise: EventLoopPromise<Void> = context.eventLoop.makePromise()
        promise.futureResult.whenComplete({ _ in context.close(promise: nil) })
        writeResponse(
            context: context,
            status: status,
            headers: [("Content-Length", "0"), ("Connection", "close")],
            promise: promise
        )
    }

    private func close(context: ChannelHandlerContext) {
        state = .closed
        pendingReads.removeAll()
        context.close(promise: nil)
    }

    private func writeResponse(
        context: ChannelHandlerContext,
        status: HTTPResponseStatus,
        headers: [(String, String)],
        promise: EventLoopPromise<Void>?
    ) {
        let head: HTTPResponseHead = .init(version: .http1_1, status: status, headers: .init(headers))
        context.write(wrapOutboundOut(.head(head)), promise: nil)
        context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: promise)
    }
}
