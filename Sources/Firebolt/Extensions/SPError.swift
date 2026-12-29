//
//  SPError.swift
//  Firebolt
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import Alamofire
import Foundation
import Mudmouth

public extension SPError {
    /// `StatusCode`の場合はHTTPステータスコード、それ以外は`nil`
    var httpStatusCode: Int? {
        guard case .StatusCode(_, let statusCode) = self else {
            return nil
        }
        return statusCode
    }

    /// 関連値も含めて同じエラーかどうかを返す
    ///
    /// `==`は表示用の`title`だけを比較するため、429と503や`Token(.Expired)`と`Token(.Invalid)`を区別できない。
    /// `StatusCode`のURLは比較しない。`DecodingFailed`は種類と発生箇所を比較する
    func matches(_ other: SPError) -> Bool {
        switch (self, other) {
        case let (.Token(lhs), .Token(rhs)):
            return lhs == rhs
        case let (.StatusCode(_, lhs), .StatusCode(_, rhs)):
            return lhs == rhs
        case let (.UnsupportedHash(lhs), .UnsupportedHash(rhs)):
            return lhs == rhs
        case let (.UnsupportedId(lhs), .UnsupportedId(rhs)):
            return lhs == rhs
        case let (.DecodingFailed(lhs), .DecodingFailed(rhs)):
            return lhs.signature == rhs.signature
        case (.StatusCode, _), (_, .StatusCode):
            // ステータスコードの`title`は他のケースと重複しうるので、`title`では比較しない
            return false
        default:
            // 残りは関連値を持たず、`title`がケースごとに異なる
            return title == other.title
        }
    }
}

extension SPError {
    /// 通信エラーを呼び出し元に返すエラーに変換する
    ///
    /// `Unauthorized`はVPNでの再ログインを引き起こすので、認証エラーの場合にだけ返す
    static func map(_ error: any Error, response: HTTPURLResponse?) -> any Error {
        if isCancellation(error) {
            return CancellationError()
        }
        if let response: HTTPURLResponse = response, !(200..<300).contains(response.statusCode) {
            return response.statusCode == 401 ? SPError.Unauthorized : SPError.StatusCode(response.url, response.statusCode)
        }
        switch error {
        case let error as AFError:
            return map(error)
        case is AuthenticationError:
            return SPError.Unauthorized
        case let error as DecodingError:
            return SPError.DecodingFailed(error)
        case let error as URLError:
            return error.code == .timedOut ? SPError.RequestTimeout : SPError.SessionTaskFailed
        default:
            return error
        }
    }

    private static func map(_ error: AFError) -> any Error {
        switch error {
        case .parameterEncodingFailed, .parameterEncoderFailed:
            return SPError.EncodingFailed
        case .responseValidationFailed:
            return SPError.ResponseValidationFailed
        case .sessionTaskFailed(let error), .createURLRequestFailed(let error), .requestAdaptationFailed(let error), .requestRetryFailed(let error, _):
            return map(error, response: nil)
        case .responseSerializationFailed(.decodingFailed(let error)):
            return map(error, response: nil)
        case .responseSerializationFailed:
            return SPError.ResponseSerializationFailed
        default:
            return SPError.SessionTaskFailed
        }
    }

    private static func isCancellation(_ error: any Error) -> Bool {
        switch error {
        case is CancellationError:
            return true
        case let error as URLError:
            return error.code == .cancelled
        case let error as AFError:
            return error.isExplicitlyCancelledError || error.underlyingError.map(isCancellation) ?? false
        default:
            return false
        }
    }
}

fileprivate extension DecodingError {
    /// エラーの種類と発生箇所
    var signature: [String] {
        switch self {
        case let .typeMismatch(type, context):
            return ["typeMismatch", String(reflecting: type)] + context.path
        case let .valueNotFound(type, context):
            return ["valueNotFound", String(reflecting: type)] + context.path
        case let .keyNotFound(key, context):
            return ["keyNotFound", key.stringValue] + context.path
        case .dataCorrupted(let context):
            return ["dataCorrupted"] + context.path
        @unknown default:
            return ["unknown", String(describing: self)]
        }
    }
}

fileprivate extension DecodingError.Context {
    var path: [String] {
        codingPath.map(\.stringValue)
    }
}
