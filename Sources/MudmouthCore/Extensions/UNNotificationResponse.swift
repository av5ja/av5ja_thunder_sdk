//
//  UNNotificationResponse.swift
//  MudmouthCore
//
//  Created by tkgstrator on 2022/11/26.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
//

import Foundation
import QuantumLeapLogging
import UserNotifications

public extension UNNotificationResponse {
    internal var headers: SP3Headers {
        guard let headers: String = notification.request.content.userInfo["headers"] as? String,
              let data = Data(base64Encoded: headers)
        else {
            return []
        }
        return decodeHeaders(from: data, field: "headers")
    }

    internal var body: SP3Headers {
        guard let body: String = notification.request.content.userInfo["body"] as? String,
              let data = Data(base64Encoded: body)
        else {
            return []
        }
        return decodeHeaders(from: data, field: "body")
    }

    private func decodeHeaders(from data: Data, field: String) -> SP3Headers {
        let decoder: JSONDecoder = .init()
        do {
            return try decoder.decode(SP3Headers.self, from: data)
        } catch {
            Logger.error("Failed to decode notification \(field): \(type(of: error)) (\(error.localizedDescription))")
            return []
        }
    }

    var origin: String? {
        headers.origin
    }

    var isNoeCountry: String? {
        headers.isNoeCountry
    }

    var lang: String? {
        headers.lang
    }

    var userAgent: String? {
        headers.agent
    }

    var bulletToken: String? {
        body.bulletToken
    }

    var gameWebToken: String? {
        headers.gameWebToken
    }

    var version: String? {
        headers.version
    }
}
