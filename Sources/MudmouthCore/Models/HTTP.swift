//
//  HTTP.swift
//  MudmouthCore
//
//  Created by tkgstrator on 2022/11/26.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
//

import Foundation
import NIOCore
import NIOHTTP1

internal enum HTTP {
    /// メモリに保持するレスポンスボディの上限(展開後のサイズにも適用する)
    ///
    /// Network Extensionは約50MBでシステムに終了されるため
    static let maxBodyBytes: Int = 2 * 1_024 * 1_024

    final class Request {
        let path: String
        let headers: SP3Headers
        /// 上限を超えたのでボディを破棄したかどうか
        private(set) var isOverflowed = false
        private let maxBodyBytes: Int
        private var buffer: ByteBuffer?
        private var decodedBody: SP3Headers?

        init(head: HTTPRequestHead, maxBodyBytes: Int = HTTP.maxBodyBytes) {
            self.path = head.uri
            self.headers = head.dictionaryObject
            self.maxBodyBytes = maxBodyBytes
        }

        /// 保持しているボディのサイズ
        var bodyBytes: Int {
            buffer?.readableBytes ?? 0
        }

        /// 展開とデコードは最初の一度だけ行う
        var body: SP3Headers {
            if let decodedBody: SP3Headers = decodedBody {
                return decodedBody
            }
            let body: SP3Headers = decode()
            decodedBody = body
            return body
        }

        /// 上限を超えた場合は保持していたデータも破棄する
        func add(_ part: ByteBuffer) {
            if isOverflowed {
                return
            }
            decodedBody = nil
            guard bodyBytes + part.readableBytes <= maxBodyBytes
            else {
                isOverflowed = true
                buffer = nil
                return
            }
            if buffer == nil {
                buffer = part
            } else {
                var part: ByteBuffer = part
                buffer?.writeBuffer(&part)
            }
        }

        private func decode() -> SP3Headers {
            guard let data: Data = buffer?.inflated(maxBytes: maxBodyBytes),
                let objects: [String: Any] = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                return []
            }
            return objects.compactMap({ object in
                guard let value: String = object.value as? String
                else {
                    return nil
                }
                return .init(key: object.key, value: value)
            })
        }
    }
}

extension HTTPRequestHead {
    var dictionaryObject: SP3Headers {
        headers.compactMap({ .init(key: $0.name, value: $0.value) })
    }
}
