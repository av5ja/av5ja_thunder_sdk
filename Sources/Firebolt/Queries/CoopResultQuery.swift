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
    
    public func asURLRequest() throws -> URLRequest {
        let url: URL = .init(unsafeString: "https://av5ja-dev.lemonandchan.workers.dev/v3/results")
        var request: URLRequest = .init(url: url)
        request.method = .post
        request.timeoutInterval = TimeInterval(10)
        request.headers.update(.contentType("application/json"))
        // 不正なデータを黙って捨てるとリザルトが欠損するので、変換できなければエラーにする
        let parameters: [String: Any] = [
            "histories": try histories.map({ history in
                [
                    "schedule": try history.schedule.dictionaryObject(),
                    "results": try history.results.map({ try $0.dictionaryObject() }),
                ] as [String: Any]
            }),
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: parameters)
        return request
    }
}

fileprivate extension CoopScheduleQuery.Schedule {
    func dictionaryObject() throws -> [String: Any] {
        let encoder: JSONEncoder = .init()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self).dictionaryObject()
    }
}

fileprivate extension Data {
    func dictionaryObject() throws -> [String: Any] {
        guard let object: [String: Any] = try? JSONSerialization.jsonObject(with: self) as? [String: Any] else {
            throw SPError.EncodingFailed
        }
        return object
    }
}
