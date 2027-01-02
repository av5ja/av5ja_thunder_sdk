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
    /// `SPError error N`のような表示にならないように、全てのケースで説明を返す
    ///
    /// ログや画面に出力されるので、レスポンスの内容を含みうる値は形式を検証してから含める
    public var errorDescription: String? {
        switch self {
        case let .DecodingFailed(error):
            error.adapterDiagnosticCode ?? title
        case let .StatusCode(_, statusCode):
            "\(title) (HTTP \(statusCode))"
        case let .UnsupportedHash(hash):
            hash.isPrintableHash ? "\(title) (\(hash))" : title
        case let .UnsupportedId(id):
            "\(title) (\(id))"
        case .Unauthorized:
            "Session expired. Reconnect via the Nintendo Switch App."
        case .Token, .FileNotFound, .DataNotFound, .EncodingFailed, .RequestTimeout, .ResponseValidationFailed,
             .ResponseSerializationFailed, .SessionTaskFailed, .UnknownError, .FatalError, .InvalidSignature:
            title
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

private extension DecodingError {
    /// アダプターが設定した固定の診断コード。それ以外の`debugDescription`はレスポンスの内容を含みうるので`nil`を返す
    var adapterDiagnosticCode: String? {
        let code: String
        switch self {
        case let .typeMismatch(_, context), let .valueNotFound(_, context), let .keyNotFound(_, context), let .dataCorrupted(context):
            code = context.debugDescription
        @unknown default:
            return nil
        }
        guard code.hasPrefix("adapter_"), code.utf8.count <= 64 else {
            return nil
        }
        return code.utf8.allSatisfy { $0.isLowercaseLetter || $0.isDigit || $0 == UInt8(ascii: "_") } ? code : nil
    }
}

private extension String {
    /// 説明に含めてよい形式のハッシュかどうか
    var isPrintableHash: Bool {
        !isEmpty && utf8.count <= 64 && utf8.allSatisfy { byte in
            byte.isLowercaseLetter || byte.isUppercaseLetter || byte.isDigit || byte == UInt8(ascii: "_") || byte == UInt8(ascii: "-")
        }
    }
}

private extension UInt8 {
    var isLowercaseLetter: Bool {
        (UInt8(ascii: "a") ... UInt8(ascii: "z")).contains(self)
    }

    var isUppercaseLetter: Bool {
        (UInt8(ascii: "A") ... UInt8(ascii: "Z")).contains(self)
    }

    var isDigit: Bool {
        (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(self)
    }
}
