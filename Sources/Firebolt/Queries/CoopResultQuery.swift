//
//  CoopResultQuery.swift
//  Thunder
//
//  Created by tkgstrator on 2023/09/05.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
//
//  Generated automatically by SplatNet3Gen, do not edit.
//

import Alamofire
import Foundation
import Mudmouth
import Thunder

public final class CoopResultQuery: URLRequestConvertible {
    public typealias ResponseType = Response

    public let histories: [CoopResultQuery.CoopHistory<Data>]

    public init(histories: [CoopResultQuery.CoopHistory<Data>]) {
        self.histories = histories
    }

    public struct Response<T: Codable>: Codable {
        public let histories: [CoopHistory<T>]
    }

    public struct CoopHistory<T: Codable>: Codable {
        public let schedule: CoopScheduleQuery.Schedule
        public let results: [T]
    }

    @available(*, deprecated, message: "Local JS adapter is now used")
    public func asURLRequest() throws -> URLRequest {
        let url: URL = ThunderEndpoint.apiBaseURL.appendingPathComponent("v3/results")
        var request: URLRequest = .init(url: url)
        request.method = .post
        request.timeoutInterval = TimeInterval(10)
        request.headers.update(.contentType("application/json"))
        // 不正なデータを黙って捨てるとリザルトが欠損するので、変換できなければエラーにする
        let parameters: [String: Any] = try [
            "histories": histories.map { history in
                try [
                    "schedule": history.schedule.dictionaryObject(),
                    "results": history.results.map { try $0.dictionaryObject() },
                ] as [String: Any]
            },
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: parameters)
        return request
    }

    /// アダプターの`results`ルートに渡すJSON
    ///
    /// プレイヤー名には対になっていないサロゲートが含まれることがあり、`JSONSerialization`は失敗するので、
    /// リザルトは形式だけを検証し、元のバイト列をそのまま埋め込んでJS側で処理する
    internal func encodeLocalPayload() throws -> Data {
        let encoder: JSONEncoder = .init(dateEncodingStrategy: .atom)
        var payload: Data = .init(#"{"histories":["#.utf8)
        for (index, history) in histories.enumerated() {
            guard let schedule: Data = try? encoder.encode(history.schedule), history.results.allSatisfy(\.isJSONObjectText) else {
                throw SPError.EncodingFailed
            }
            if index > 0 {
                payload.append(UInt8(ascii: ","))
            }
            payload.append(contentsOf: #"{"schedule":"#.utf8)
            payload.append(schedule)
            payload.append(contentsOf: #","results":["#.utf8)
            payload.append(contentsOf: history.results.joined(separator: ",".utf8))
            payload.append(contentsOf: "]}".utf8)
        }
        payload.append(contentsOf: "]}".utf8)
        return payload
    }
}

private extension CoopScheduleQuery.Schedule {
    func dictionaryObject() throws -> [String: Any] {
        let encoder: JSONEncoder = .init()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self).dictionaryObject()
    }
}

private extension Data {
    /// UTF-8で書かれた、ただ1つのJSONオブジェクトかどうか。対になっていないサロゲートは許容する
    var isJSONObjectText: Bool {
        let isContent: (UInt8) -> Bool = { ![0x20, 0x09, 0x0A, 0x0D].contains($0) }
        // `JSONSerialization`はUTF-16なども受け付けるので、先にUTF-8であることを確認する
        guard first(where: isContent) == UInt8(ascii: "{"),
              last(where: isContent) == UInt8(ascii: "}"),
              String(data: self, encoding: .utf8) != nil
        else {
            return false
        }
        let isObject: (Data) -> Bool = { (try? JSONSerialization.jsonObject(with: $0)) is [String: Any] }
        return isObject(self) || isObject(replacingUnpairedSurrogates())
    }

    /// 対になっていないサロゲートのエスケープを`\uFFFD`に置き換える。検証にだけ利用する
    func replacingUnpairedSurrogates() -> Data {
        var bytes: [UInt8] = .init(self)
        /// `index`から始まる`\uXXXX`の値
        func escapedUnit(at index: Int) -> UInt16? {
            guard index + 6 <= bytes.count, bytes[index] == UInt8(ascii: "\\"), bytes[index + 1] == UInt8(ascii: "u") else {
                return nil
            }
            let digits: ArraySlice<UInt8> = bytes[index + 2 ..< index + 6]
            return digits.reduce(into: UInt16?.some(0)) { value, digit in
                value = value.flatMap { value in Character(.init(digit)).hexDigitValue.map { value << 4 | UInt16($0) } }
            }
        }
        var index: Int = 0
        while index < bytes.count {
            guard bytes[index] == UInt8(ascii: "\\") else {
                index += 1
                continue
            }
            guard let unit: UInt16 = escapedUnit(at: index) else {
                // `\\ud800`の`\\`のように、エスケープされた文字を次のエスケープの先頭と誤認しない
                index += 2
                continue
            }
            if UTF16.isLeadSurrogate(unit), let next: UInt16 = escapedUnit(at: index + 6), UTF16.isTrailSurrogate(next) {
                index += 12
                continue
            }
            if UTF16.isSurrogate(unit) {
                bytes.replaceSubrange(index + 2 ..< index + 6, with: "FFFD".utf8)
            }
            index += 6
        }
        return Data(bytes)
    }

    func dictionaryObject() throws -> [String: Any] {
        guard let object: [String: Any] = try? JSONSerialization.jsonObject(with: self) as? [String: Any] else {
            throw SPError.EncodingFailed
        }
        return object
    }
}
