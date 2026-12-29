//
//  StubURLProtocol.swift
//  FireboltTests
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import Foundation

/// 全てのリクエストを横取りして、ネットワークに接続せずに応答する。`handler`が`nil`を返すと応答しない
internal final class StubURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest) -> Result<(status: Int, data: Data), any Error>?

    private static let state: Locked<Handler?> = .init(nil)

    static var handler: Handler? {
        get { state.withValue({ $0 }) }
        set { state.withValue({ $0 = newValue }) }
    }

    override static func canInit(with request: URLRequest) -> Bool {
        true
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.handler, let url: URL = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        switch handler(request) {
        case .some(.success(let (status, data))):
            guard let response: HTTPURLResponse = .init(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil) else {
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        case .some(.failure(let error)):
            client?.urlProtocol(self, didFailWithError: error)
        case .none:
            break
        }
    }

    override func stopLoading() {}
}

extension URLRequest {
    var isSplatNet3: Bool {
        url?.host == "api.lp1.av5ja.srv.nintendo.net"
    }

    /// URLProtocolに渡されるリクエストのボディは`httpBodyStream`に変換されている
    var bodyData: Data {
        guard let stream: InputStream = httpBodyStream else {
            return httpBody ?? Data()
        }
        stream.open()
        defer { stream.close() }
        var data: Data = .init()
        var buffer: [UInt8] = .init(repeating: 0, count: 4_096)
        while true {
            let count: Int = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else {
                return data
            }
            data.append(contentsOf: buffer[..<count])
        }
    }
}
