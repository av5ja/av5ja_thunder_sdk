//
//  MITMServer.swift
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

/// SplatNet 3のトークンを取得するためのローカルプロキシ
///
/// `stop()`したインスタンスは再利用できない。停止より後に届いた`start()`は失敗するので、
/// 起動処理の途中で停止されてもサーバーが残ることはない。
public final class MITMServer: Sendable {
    /// プロキシが待ち受けるポート
    public static let defaultPort: Int = 6_836
    /// CONNECTを許可するホスト
    public static let defaultAllowedHosts: Set<String> = ["api.lp1.av5ja.srv.nintendo.net"]

    private let server: LoopbackServer

    /// TLSの設定はここで一度だけ作成し、全ての接続で使い回す
    /// - Throws: 証明書または秘密鍵が不正な場合
    public init(
        configuration: Configuration,
        port: Int = MITMServer.defaultPort,
        allowedHosts: Set<String> = MITMServer.defaultAllowedHosts
    ) throws {
        let serverContext: NIOSSLContext = try configuration.makeServerContext()
        let clientContext: NIOSSLContext = try .init(configuration: .makeClientConfiguration())
        let connector: ConnectHandler.Connector = ConnectHandler.makeTLSConnector(context: clientContext)
        self.server = .init(port: port, childChannelInitializer: { channel in
            channel.pipeline.addHandlers([
                ByteToMessageHandler(HTTPRequestDecoder(leftOverBytesStrategy: .forwardBytes)),
                HTTPResponseEncoder(),
                ConnectHandler(allowedHosts: allowedHosts, connector: connector),
                NIOSSLServerHandler(context: serverContext),
                ByteToMessageHandler(HTTPRequestDecoder(leftOverBytesStrategy: .forwardBytes)),
                HTTPResponseEncoder(),
                ProxyHandler(),
            ])
        })
    }

    deinit {
        server.invalidate()
    }

    /// 起動済みなら何もしない
    public func start() async throws {
        try await server.start().value
    }

    /// ポートとイベントループを解放する。何度呼んでも良い
    public func stop() async {
        _ = await server.invalidate().result
    }

    /// 待ち受け中のポート(停止中は`nil`)
    func boundPort() async -> Int? {
        await server.localAddress()?.port
    }
}
