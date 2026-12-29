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
