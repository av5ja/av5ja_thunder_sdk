//
//  SPError.swift
//  MudmouthCore
//
//  Created by tkgstrator on 2021/07/13.
//  Copyright © 2021 Magi, Corporation. All rights reserved.
//

import Foundation

public enum SPError: Error, Equatable {
    public static func == (lhs: SPError, rhs: SPError) -> Bool {
        lhs.title == rhs.title
    }

    /// トークンエラー
    case Token(TokenErrorReason)
    /// ファイルが見つからない
    case FileNotFound
    /// データが見つからない
    case DataNotFound
    /// デコード失敗
    case DecodingFailed(DecodingError)
    /// エンコード失敗
    case EncodingFailed
    /// 未サポートのハッシュ
    case UnsupportedHash(String)
    /// 未サポートのID
    case UnsupportedId(Int)
    /// タイムアウト
    case RequestTimeout
    /// ステータスコードエラー
    case StatusCode(URL?, Int)
    /// レスポンスエラー
    case ResponseValidationFailed
    /// レスポンスエラー
    case ResponseSerializationFailed
    /// セッション確立失敗
    case SessionTaskFailed
    /// 未認証エラー
    case Unauthorized
    /// 未知のエラー
    case UnknownError
    /// 致命的なエラー
    case FatalError
    /// 署名エラー
    case InvalidSignature

    public enum TokenErrorReason {
        case Invalid
        case Expired
        case DataCorrupted
    }

    public var title: String {
        switch self {
        case .Token:
            "Token Error"
        case .FileNotFound:
            "File Not Found"
        case .DataNotFound:
            "Data Not Found"
        case .DecodingFailed:
            "Decoding Failed"
        case .EncodingFailed:
            "Encoding Failed"
        case .UnsupportedHash:
            "Unsupported Hash"
        case .UnsupportedId:
            "Unsupported Id"
        case .RequestTimeout:
            "Request Timeout"
        case let .StatusCode(_, statusCode):
            switch statusCode {
            case 400:
                "Bad Request"
            case 403:
                "Forbidden"
            case 404:
                "Not Found"
            case 500:
                "Unavailable"
            case 530:
                "Tunnel Error"
            default:
                "Unsupported Status"
            }
        case .ResponseValidationFailed:
            "Validation Failed"
        case .ResponseSerializationFailed:
            "Serialization Failed"
        case .SessionTaskFailed:
            "Session Task Failed"
        case .Unauthorized:
            "Unauthorized"
        case .UnknownError:
            "Unknown Error"
        case .FatalError:
            "Fatal Error"
        case .InvalidSignature:
            "Invalid Signature"
        }
    }
}

extension SPError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .Token:
            nil
        case let .DecodingFailed(error):
            switch error {
            case let .typeMismatch(_, context):
                context.debugDescription
            case let .valueNotFound(_, context):
                context.debugDescription
            case let .keyNotFound(_, context):
                context.debugDescription
            case let .dataCorrupted(context):
                context.debugDescription
            @unknown default:
                nil
            }
        case .FileNotFound:
            nil
        case .DataNotFound:
            nil
        case .StatusCode:
            nil
        case .Unauthorized:
            "Session expired. Reconnect via the Nintendo Switch App."
        default:
            nil
        }
    }

    public var failureReason: String? {
        switch self {
        case .Token:
            nil
        case let .DecodingFailed(error):
            error.failureReason
        case .FileNotFound:
            nil
        case .DataNotFound:
            nil
        case .StatusCode:
            nil
        default:
            nil
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .Token:
            nil
        case let .DecodingFailed(error):
            error.recoverySuggestion
        case .FileNotFound:
            nil
        case .DataNotFound:
            nil
        case .StatusCode:
            nil
        default:
            nil
        }
    }
}
