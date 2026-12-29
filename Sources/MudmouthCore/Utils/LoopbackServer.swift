//
//  LoopbackServer.swift
//  MudmouthCore
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import Foundation
import NIOCore
import NIOPosix

internal enum LoopbackServerError: Error, Equatable {
    /// `invalidate()`されたサーバーは再起動できない
    case invalidated
}

/// 直列化された処理の結果を受け取るための入れ物(書き込みの完了を待ってから読むこと)
private final class UncheckedBox<Value>: @unchecked Sendable {
    var value: Value

    init(_ value: Value) {
        self.value = value
    }
}

/// 127.0.0.1だけで待ち受けるサーバーのライフサイクル
///
/// 起動と停止は呼び出した順に一つずつ実行されるので、`stop()`の直後に`start()`しても
/// ポートの取り合いにならない。
///
/// `@unchecked Sendable`: `tail`は`lock`で保護される。`running`と`isInvalidated`は
/// `tail`で直列化された処理の中からしか触らない。
internal final class LoopbackServer: @unchecked Sendable {
    private struct Running {
        let group: MultiThreadedEventLoopGroup
        let channel: Channel
    }

    private let port: Int
    private let childChannelInitializer: @Sendable (Channel) -> EventLoopFuture<Void>
    private let lock: NSLock = .init()
    private var tail: Task<Void, Error>?
    private var running: Running?
    private var isInvalidated = false

    init(port: Int, childChannelInitializer: @escaping @Sendable (Channel) -> EventLoopFuture<Void>) {
        self.port = port
        self.childChannelInitializer = childChannelInitializer
    }

    /// 起動済みなら何もしない
    @discardableResult
    func start() -> Task<Void, Error> {
        enqueue({ try await self.performStart() })
    }

    /// 停止済みなら何もしない
    @discardableResult
    func stop() -> Task<Void, Error> {
        enqueue({ await self.performStop() })
    }

    /// 停止して、以降の`start()`を失敗させる
    @discardableResult
    func invalidate() -> Task<Void, Error> {
        enqueue({
            self.isInvalidated = true
            await self.performStop()
        })
    }

    /// 待ち受け中のアドレス(停止中は`nil`)
    func localAddress() async -> SocketAddress? {
        let address: UncheckedBox<SocketAddress?> = .init(nil)
        _ = await enqueue({ address.value = self.running?.channel.localAddress }).result
        return address.value
    }

    private func enqueue(_ operation: @escaping @Sendable () async throws -> Void) -> Task<Void, Error> {
        lock.withLock({
            let previous: Task<Void, Error>? = tail
            let task: Task<Void, Error> = .init(operation: {
                _ = await previous?.result
                try await operation()
            })
            tail = task
            return task
        })
    }

    private func performStart() async throws {
        if isInvalidated {
            throw LoopbackServerError.invalidated
        }
        if let running: Running = running {
            if running.channel.isActive {
                return
            }
            // 待ち受けが外部要因で閉じられていた場合はスレッドを解放してから作り直す
            await performStop()
        }
        let group: MultiThreadedEventLoopGroup = .init(numberOfThreads: 1)
        do {
            let channel: Channel = try await ServerBootstrap(group: group)
                .serverChannelOption(ChannelOptions.backlog, value: 256)
                .serverChannelOption(ChannelOptions.socket(SOL_SOCKET, SO_REUSEADDR), value: 1)
                .childChannelInitializer(childChannelInitializer)
                .childChannelOption(ChannelOptions.socket(IPPROTO_TCP, TCP_NODELAY), value: 1)
                .childChannelOption(ChannelOptions.socket(SOL_SOCKET, SO_REUSEADDR), value: 1)
                .bind(host: "127.0.0.1", port: port)
                .get()
            running = .init(group: group, channel: channel)
        } catch {
            try? await group.shutdownGracefully()
            throw error
        }
    }

    private func performStop() async {
        guard let running: Running = running
        else {
            return
        }
        self.running = nil
        try? await running.channel.close()
        // 接続中の子チャネルもここで全て閉じられる
        try? await running.group.shutdownGracefully()
    }
}
