//
//  CertificateServer.swift
//  MudmouthCore
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import Foundation
import NIOCore
import NIOHTTP1
import QuantumLeapLogging

/// 接続ごとに作成され、リクエストの内容に関わらず証明書を返す
internal final class CertificateHandler: ChannelInboundHandler {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    private let pemString: String

    init(pemString: String) {
        self.pemString = pemString
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        guard case .end = unwrapInboundIn(data)
        else {
            return
        }
        let headers: HTTPHeaders = .init([
            ("Content-Length", String(pemString.utf8.count)),
            ("Content-Type", "application/x-x509-ca-cert"),
        ])
        let head: HTTPResponseHead = .init(version: .http1_1, status: .ok, headers: headers)
        let buffer: ByteBuffer = context.channel.allocator.buffer(string: pemString)
        context.write(wrapOutboundOut(.head(head)), promise: nil)
        context.write(wrapOutboundOut(.body(.byteBuffer(buffer))), promise: nil)
        context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        Logger.error(error.localizedDescription)
        context.close(promise: nil)
    }
}

/// ルート証明書をSafariに渡すためのサーバー
///
/// `@unchecked Sendable`: `pemString`は`lock`で保護される。
internal final class CertificateServer: @unchecked Sendable {
    static let defaultPort: Int = 8_888

    private let port: Int
    private let lock: NSLock = .init()
    private var pemString: String = ""
    private lazy var server: LoopbackServer = .init(port: port, childChannelInitializer: { [weak self] channel in
        let pemString: String = self?.currentPEMString ?? ""
        return channel.pipeline
            .configureHTTPServerPipeline()
            .flatMap({ channel.pipeline.addHandler(CertificateHandler(pemString: pemString)) })
    })

    private var currentPEMString: String {
        lock.withLock({ pemString })
    }

    init(port: Int = CertificateServer.defaultPort) {
        self.port = port
    }

    /// 起動済みなら配信する証明書だけを差し替える
    @discardableResult
    func start(pemString: String) -> Task<Void, Error> {
        let server: LoopbackServer = lock.withLock({
            self.pemString = pemString
            return self.server
        })
        return server.start()
    }

    @discardableResult
    func stop() -> Task<Void, Error> {
        lock.withLock({ server }).stop()
    }

    func boundPort() async -> Int? {
        await lock.withLock({ server }).localAddress()?.port
    }
}
