import Foundation
import os

/// 通信を行わずに、登録されたレスポンスを返す
internal final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    struct Stub: Sendable {
        var statusCode: Int = 200
        var mimeType: String = "image/png"
        var body: Data = .init("image".utf8)
    }

    struct State: Sendable {
        var stubs: [URL: Stub] = [:]
        var requestedURLs: [URL] = []
        var active: Int = 0
        var maxActive: Int = 0
    }

    static let state: OSAllocatedUnfairLock<State> = .init(initialState: .init())

    static func makeSession() -> URLSession {
        let configuration: URLSessionConfiguration = .ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        // 同時接続数の制限がURLSessionではなくダウンロード側で行われていることを確認するため、上限を外す
        configuration.httpMaximumConnectionsPerHost = 100
        return .init(configuration: configuration)
    }

    // swiftlint:disable:next static_over_final_class
    override class func canInit(with request: URLRequest) -> Bool { true }

    // swiftlint:disable:next static_over_final_class
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url: URL = request.url else {
            return
        }
        let stub: Stub? = Self.state.withLock({ state in
            state.requestedURLs.append(url)
            state.active += 1
            state.maxActive = max(state.maxActive, state.active)
            return state.stubs[url]
        })
        // リクエストが重なるように、少し遅らせて応答する
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.02, execute: { [self] in
            Self.state.withLock({ $0.active -= 1 })
            guard let stub,
                  let response: HTTPURLResponse = .init(
                    url: url,
                    statusCode: stub.statusCode,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": stub.mimeType]
                  )
            else {
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: stub.body)
            client?.urlProtocolDidFinishLoading(self)
        })
    }

    override func stopLoading() {}
}
