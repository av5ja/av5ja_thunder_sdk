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
        guard case let .StatusCode(_, statusCode) = self else {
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
            lhs == rhs
        case let (.StatusCode(_, lhs), .StatusCode(_, rhs)):
            lhs == rhs
        case let (.UnsupportedHash(lhs), .UnsupportedHash(rhs)):
            lhs == rhs
        case let (.UnsupportedId(lhs), .UnsupportedId(rhs)):
            lhs == rhs
        case let (.DecodingFailed(lhs), .DecodingFailed(rhs)):
            lhs.signature == rhs.signature
        case (.StatusCode, _), (_, .StatusCode):
            // ステータスコードの`title`は他のケースと重複しうるので、`title`では比較しない
            false
        default:
            // 残りは関連値を持たず、`title`がケースごとに異なる
            title == other.title
        }
    }
}

extension SPError {
    /// SplatNet3のホスト名
    static let splatNetHost: String = "api.lp1.av5ja.srv.nintendo.net"

    /// 再ログインが必要なステータスコードかどうかを返す
    ///
    /// SplatNet3は認証情報が無効な場合に403を返すことがあるが、他のホストの403は再ログインしても解決しない
    static func isAuthenticationStatus(_ statusCode: Int, for url: URL?) -> Bool {
        statusCode == 401 || (statusCode == 403 && url?.host?.lowercased() == splatNetHost)
    }

    /// 通信エラーを呼び出し元に返すエラーに変換する
    ///
    /// `Unauthorized`はVPNでの再ログインを引き起こすので、認証エラーの場合にだけ返す
    static func map(_ error: any Error, response: HTTPURLResponse?) -> any Error {
        if isCancellation(error) {
            return CancellationError()
        }
        if let response: HTTPURLResponse = response, !(200 ..< 300).contains(response.statusCode) {
            return isAuthenticationStatus(response.statusCode, for: response.url)
                ? SPError.Unauthorized
                : SPError.StatusCode(response.url, response.statusCode)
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
            SPError.EncodingFailed
        case .responseValidationFailed:
            SPError.ResponseValidationFailed
        case let .sessionTaskFailed(error), let .createURLRequestFailed(error), let .requestAdaptationFailed(error), let .requestRetryFailed(error, _):
            map(error, response: nil)
        case let .responseSerializationFailed(.decodingFailed(error)):
            map(error, response: nil)
        case .responseSerializationFailed:
            SPError.ResponseSerializationFailed
        default:
            SPError.SessionTaskFailed
        }
    }

    private static func isCancellation(_ error: any Error) -> Bool {
        switch error {
        case is CancellationError:
            true
        case let error as URLError:
            error.code == .cancelled
        case let error as AFError:
            error.isExplicitlyCancelledError || error.underlyingError.map(isCancellation) ?? false
        default:
            false
        }
    }
}

private extension DecodingError {
    /// エラーの種類と発生箇所
    var signature: [String] {
        switch self {
        case let .typeMismatch(type, context):
            ["typeMismatch", String(reflecting: type)] + context.path
        case let .valueNotFound(type, context):
            ["valueNotFound", String(reflecting: type)] + context.path
        case let .keyNotFound(key, context):
            ["keyNotFound", key.stringValue] + context.path
        case let .dataCorrupted(context):
            ["dataCorrupted"] + context.path
        @unknown default:
            ["unknown", String(describing: self)]
        }
    }
}

private extension DecodingError.Context {
    var path: [String] {
        codingPath.map(\.stringValue)
    }
}
