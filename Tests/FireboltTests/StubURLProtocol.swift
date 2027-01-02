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
    typealias HeaderProvider = @Sendable (URLRequest) -> [String: String]

    private static let state: Locked<(handler: Handler?, headers: HeaderProvider?)> = .init((nil, nil))

    /// `nil`を設定すると`headers`も元に戻る
    static var handler: Handler? {
        get { state.withValue { $0.handler } }
        set {
            state.withValue {
                $0.handler = newValue
                if newValue == nil {
                    $0.headers = nil
                }
            }
        }
    }

    /// 未設定か空を返すと`Content-Type: application/json`を送る。3xxで`Location`を指定するとリダイレクトする
    static var headers: HeaderProvider? {
        get { state.withValue { $0.headers } }
        set { state.withValue { $0.headers = newValue } }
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
            respond(url: url, status: status, data: data)
        case let .some(.failure(error)):
            client?.urlProtocol(self, didFailWithError: error)
        case .none:
            break
        }
    }

    override func stopLoading() {}

    private func respond(url: URL, status: Int, data: Data) {
        let custom: [String: String] = Self.headers?(request) ?? [:]
        let headers: [String: String] = custom.isEmpty ? ["Content-Type": "application/json"] : custom
        guard let response: HTTPURLResponse = .init(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else {
            return
        }
        if (300 ..< 400).contains(status), let location: URL = headers["Location"].flatMap({ URL(string: $0, relativeTo: url) }) {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: location.absoluteURL), redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        // 上限を超えた時点で打ち切られることを確認できるように分割して送る
        var rest: Data.SubSequence = data[...]
        repeat {
            client?.urlProtocol(self, didLoad: Data(rest.prefix(8_192)))
            rest = rest.dropFirst(8_192)
        } while !rest.isEmpty
        client?.urlProtocolDidFinishLoading(self)
    }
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
