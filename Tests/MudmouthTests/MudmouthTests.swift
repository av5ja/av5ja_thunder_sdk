import Foundation
import Gzip
import NIO
import NIOHTTP1
import XCTest

@testable import MudmouthCore

private let allowedHost: String = "api.lp1.av5ja.srv.nintendo.net"

private final class InactiveRecorder: ChannelInboundHandler {
    typealias InboundIn = NIOAny

    private(set) var isInactive = false

    func channelInactive(context: ChannelHandlerContext) {
        isInactive = true
        context.fireChannelInactive()
    }
}

internal final class MudmouthTests: XCTestCase {
    // MARK: - ConnectAuthority

    func testAuthorityParsing() {
        XCTAssertEqual(ConnectAuthority("Example.com:443"), .init(host: "example.com", port: 443))
        XCTAssertEqual(ConnectAuthority("[::1]:443"), .init(host: "::1", port: 443))
        let malformed: [String] = [
            "", ":", ":443", "example.com", "example.com:", "example.com:https", "example.com:+443",
            "example.com:0", "example.com:65536", "example.com:99999999999999999999", "example.com:443:443",
            "::1:443", "[::1]", "[::1]443", "[::1", "[]:443",
        ]
        for authority: String in malformed {
            XCTAssertNil(ConnectAuthority(authority), authority)
        }
    }

    // MARK: - ConnectHandler

    private func assertRejected(
        uri: String,
        status: HTTPResponseStatus,
        method: HTTPMethod = .CONNECT,
        line: UInt = #line
    ) throws {
        var connectCount = 0
        let channel: EmbeddedChannel = .init(handler: ConnectHandler(allowedHosts: [allowedHost], connector: { eventLoop, _ in
            connectCount += 1
            return eventLoop.makeFailedFuture(ChannelError.connectPending)
        }))
        try channel.connect(to: .init(ipAddress: "127.0.0.1", port: 1)).wait()
        try channel.writeInbound(HTTPServerRequestPart.head(.init(version: .http1_1, method: method, uri: uri)))
        // 拒否した後に届いたデータは無視する
        try channel.writeInbound(HTTPServerRequestPart.end(nil))
        guard case .head(let head) = try channel.readOutbound(as: HTTPServerResponsePart.self)
        else {
            XCTFail("Missing response head", line: line)
            return
        }
        XCTAssertEqual(head.status, status, line: line)
        channel.embeddedEventLoop.run()
        XCTAssertFalse(channel.isActive, line: line)
        XCTAssertEqual(connectCount, 0, line: line)
    }

    func testConnectRejectsMalformedAuthority() throws {
        try assertRejected(uri: allowedHost, status: .badRequest)
        try assertRejected(uri: "\(allowedHost):https", status: .badRequest)
        try assertRejected(uri: "", status: .badRequest)
        try assertRejected(uri: "::1:443", status: .badRequest)
    }

    func testConnectRejectsDisallowedTarget() throws {
        try assertRejected(uri: "example.com:443", status: .forbidden)
        try assertRejected(uri: "[::1]:443", status: .forbidden)
        try assertRejected(uri: "\(allowedHost):80", status: .forbidden)
        try assertRejected(uri: "\(allowedHost).example.com:443", status: .forbidden)
        try assertRejected(uri: "/", status: .methodNotAllowed, method: .GET)
    }

    func testConnectReturnsBadGatewayWhenUpstreamFails() throws {
        let channel: EmbeddedChannel = .init(handler: ConnectHandler(allowedHosts: [allowedHost], connector: { eventLoop, _ in
            eventLoop.makeFailedFuture(ChannelError.eof)
        }))
        try channel.connect(to: .init(ipAddress: "127.0.0.1", port: 1)).wait()
        let head: HTTPRequestHead = .init(version: .http1_1, method: .CONNECT, uri: "\(allowedHost):443")
        try channel.writeInbound(HTTPServerRequestPart.head(head))
        try channel.writeInbound(HTTPServerRequestPart.end(nil))
        guard case .head(let response) = try channel.readOutbound(as: HTTPServerResponsePart.self)
        else {
            XCTFail("Missing response head")
            return
        }
        XCTAssertEqual(response.status, .badGateway)
        channel.embeddedEventLoop.run()
        XCTAssertFalse(channel.isActive)
    }

    func testConnectTunnelsDataAndClosesPartner() throws {
        let eventLoop: EmbeddedEventLoop = .init()
        let client: EmbeddedChannel = .init(loop: eventLoop)
        try client.connect(to: .init(ipAddress: "127.0.0.1", port: 2)).wait()
        let promise: EventLoopPromise<Channel> = eventLoop.makePromise()
        let channel: EmbeddedChannel = .init(handlers: [
            ByteToMessageHandler(HTTPRequestDecoder(leftOverBytesStrategy: .forwardBytes)),
            HTTPResponseEncoder(),
            ConnectHandler(allowedHosts: [allowedHost], connector: { _, authority in
                XCTAssertEqual(authority, .init(host: allowedHost, port: 443))
                return promise.futureResult
            }),
        ], loop: eventLoop)
        try channel.connect(to: .init(ipAddress: "127.0.0.1", port: 1)).wait()

        // 接続が完了する前に届いたデータも失われず、HTTPとして解釈されてクラッシュもしない
        try channel.writeInbound(ByteBuffer(string: "CONNECT \(allowedHost):443 HTTP/1.1\r\n\r\nearly"))
        eventLoop.run()
        try channel.writeInbound(ByteBuffer(string: "data"))
        XCTAssertNil(try channel.readOutbound(as: ByteBuffer.self))
        promise.succeed(client)
        eventLoop.run()

        let response: ByteBuffer = try XCTUnwrap(try channel.readOutbound(as: ByteBuffer.self))
        XCTAssertTrue(String(buffer: response).hasPrefix("HTTP/1.1 200 OK\r\n"))
        var forwarded: String = ""
        while let buffer: ByteBuffer = try client.readOutbound(as: ByteBuffer.self) {
            forwarded += String(buffer: buffer)
        }
        XCTAssertEqual(forwarded, "earlydata")

        channel.close(promise: nil)
        eventLoop.run()
        XCTAssertFalse(client.isActive)
    }

    // MARK: - ProxyHandler

    func testProxyPropagatesChannelInactive() throws {
        var captured: [HTTP.Request] = []
        let recorder: InactiveRecorder = .init()
        let channel: EmbeddedChannel = .init(handlers: [ProxyHandler(onCapture: { captured.append($0) }), recorder])
        try channel.connect(to: .init(ipAddress: "127.0.0.1", port: 1)).wait()
        try sendRequest(uri: "/api/bullet_tokens", to: channel)
        try channel.writeOutbound(HTTPClientResponsePart.body(ByteBuffer(string: "partial")))
        _ = try channel.finish(acceptAlreadyClosed: true)
        XCTAssertTrue(recorder.isInactive)
        XCTAssertTrue(captured.isEmpty)
    }

    func testProxyCapturesOnlyTheTokenResponse() throws {
        var captured: [HTTP.Request] = []
        let channel: EmbeddedChannel = .init(handler: ProxyHandler(onCapture: { captured.append($0) }))
        try channel.connect(to: .init(ipAddress: "127.0.0.1", port: 1)).wait()
        try sendRequest(uri: "/", to: channel)
        try sendRequest(uri: "/api/bullet_tokens", to: channel)
        try sendResponse(body: .init(string: #"{"bulletToken":"other"}"#), to: channel)
        XCTAssertTrue(captured.isEmpty)
        try sendResponse(body: .init(bytes: try Data(#"{"bulletToken":"token"}"#.utf8).gzipped()), to: channel)
        XCTAssertEqual(captured.count, 1)
        XCTAssertEqual(captured.first?.body.bulletToken, "token")
        _ = try channel.finish(acceptAlreadyClosed: true)
    }

    func testProxyForwardsButDoesNotCaptureOversizedResponse() throws {
        var captured: [HTTP.Request] = []
        let channel: EmbeddedChannel = .init(handler: ProxyHandler(onCapture: { captured.append($0) }))
        try channel.connect(to: .init(ipAddress: "127.0.0.1", port: 1)).wait()
        try sendRequest(uri: "/api/bullet_tokens", to: channel)
        let body: ByteBuffer = .init(repeating: 0, count: HTTP.maxBodyBytes + 1)
        try sendResponse(body: body, to: channel)
        XCTAssertTrue(captured.isEmpty)
        guard case .body(.byteBuffer(let forwarded)) = try channel.readOutbound(as: HTTPServerResponsePart.self)
        else {
            XCTFail("Missing response body")
            return
        }
        XCTAssertEqual(forwarded.readableBytes, body.readableBytes)
        _ = try channel.finish(acceptAlreadyClosed: true)
    }

    private func sendRequest(uri: String, to channel: EmbeddedChannel) throws {
        try channel.writeInbound(HTTPServerRequestPart.head(.init(version: .http1_1, method: .POST, uri: uri)))
        try channel.writeInbound(HTTPServerRequestPart.end(nil))
    }

    private func sendResponse(body: ByteBuffer, to channel: EmbeddedChannel) throws {
        try channel.writeOutbound(HTTPClientResponsePart.body(body))
        try channel.writeOutbound(HTTPClientResponsePart.end(nil))
    }

    // MARK: - HTTP

    private func makeRequest(maxBodyBytes: Int = HTTP.maxBodyBytes) -> HTTP.Request {
        .init(head: .init(version: .http1_1, method: .POST, uri: "/"), maxBodyBytes: maxBodyBytes)
    }

    func testBodyDecodesSplitGzip() throws {
        let data: Data = try Data(#"{"bulletToken":"token","lang":"ja-JP","unknown":"value"}"#.utf8).gzipped()
        let request: HTTP.Request = makeRequest()
        request.add(.init(bytes: data.prefix(10)))
        XCTAssertTrue(request.body.isEmpty)
        // 追加のデータが届いたらキャッシュを使わない
        request.add(.init(bytes: data.dropFirst(10)))
        XCTAssertEqual(request.body.bulletToken, "token")
        XCTAssertEqual(request.body.lang, "ja-JP")
        XCTAssertEqual(request.body.count, 2)
    }

    func testBodyDecodesUncompressedJSON() {
        let request: HTTP.Request = makeRequest()
        request.add(.init(string: #"{"bulletToken":"token"}"#))
        XCTAssertEqual(request.body.bulletToken, "token")
    }

    func testBodyIsDiscardedOverTheLimit() {
        let request: HTTP.Request = makeRequest(maxBodyBytes: 8)
        request.add(.init(string: "12345678"))
        XCTAssertFalse(request.isOverflowed)
        XCTAssertEqual(request.bodyBytes, 8)
        request.add(.init(string: "9"))
        XCTAssertTrue(request.isOverflowed)
        XCTAssertEqual(request.bodyBytes, 0)
        request.add(.init(string: "1"))
        XCTAssertEqual(request.bodyBytes, 0)
    }

    func testInflationIsLimited() throws {
        let data: Data = .init(repeating: 0, count: 100_000)
        let buffer: ByteBuffer = .init(bytes: try data.gzipped())
        XCTAssertLessThan(buffer.readableBytes, 1_000)
        XCTAssertEqual(buffer.inflated(maxBytes: 100_000), data)
        XCTAssertNil(buffer.inflated(maxBytes: 99_999))
        XCTAssertNil(buffer.getSlice(at: 0, length: 20)?.inflated(maxBytes: 100_000))
    }

    // MARK: - SP3Header

    func testHeaderParsing() {
        let headers: HTTPHeaders = .init([
            ("Cookie", "_dnt=0; _gtoken=abc.DEF-1_2; other=1"),
            ("User-Agent", "agent"),
            ("x-web-view-ver", "6.0.0"),
            ("X-Unknown", "ignored"),
        ])
        let head: HTTPRequestHead = .init(version: .http1_1, method: .POST, uri: "/", headers: headers)
        let parsed: SP3Headers = head.dictionaryObject
        XCTAssertEqual(parsed.count, 3)
        XCTAssertEqual(parsed.gameWebToken, "abc.DEF-1_2")
        XCTAssertEqual(parsed.agent, "agent")
        XCTAssertEqual(parsed.version, "6.0.0")
        XCTAssertNil(parsed.bulletToken)
        XCTAssertNil(SP3Headers().gameWebToken)
    }
}
