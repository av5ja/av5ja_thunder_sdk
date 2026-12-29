//
//  JWT.swift
//  Firebolt
//
//  Created by tkgstrator on 2022/11/26.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
//

import Foundation
import Mudmouth

public struct JWT<T: PayloadType>: Codable {
    /// ヘッダー
    let header: Header
    /// ペイロード
    let payload: T
    /// 署名
    let signature: String

    public let rawValue: String

    public var isRefreshNeeded: Bool {
        Date() > payload.exp
    }

    internal struct Header: Codable {
        let alg: Algorithm
    }

    internal enum Algorithm: String, CaseIterable, Codable {
        case HS256
        case RS256
    }

    /// 不正な形式のトークンの場合は`SPError.Token(.DataCorrupted)`を投げる
    public init(rawValue: String) throws {
        let values: [String] = rawValue.components(separatedBy: ".")
        guard values.count == 3, let signature: String = values.last, !signature.isEmpty else {
            throw SPError.Token(.DataCorrupted)
        }
        self.header = try Self.decode(Header.self, from: values[0])
        self.payload = try Self.decode(T.self, from: values[1])
        self.signature = signature
        self.rawValue = rawValue
    }

    private static func decode<U: Decodable>(_ type: U.Type, from segment: String) throws -> U {
        guard let stringValue: String = segment.base64DecodedString else {
            throw SPError.Token(.DataCorrupted)
        }
        let decoder: JSONDecoder = .init(dateDecodingStrategy: .secondsSince1970)
        do {
            return try decoder.decode(type, from: Data(stringValue.utf8))
        } catch {
            throw SPError.Token(.DataCorrupted)
        }
    }
}

public extension JWT {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        try self.init(rawValue: container.decode(String.self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
