//
//  CoopHistoryDetail.swift
//  Firebolt
//
//  Created by tkgstrator on 2022/11/26.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
//

import Foundation
import Mudmouth

public enum CoopHistoryDetail {
    // 公開APIなので型名は変更できない
    // swiftlint:disable:next type_name
    public struct Id: Codable {
        public let nplnUserId: String
        public let playTime: Date
        public let uuid: UUID
        
        init(_ value: String) throws {
            guard let decodedString = value.base64DecodedString,
                  let nplnUserId: String = decodedString.capture(pattern: #"-u-([a-z0-9]{20})"#, group: 1),
                  let playTime: Date = decodedString.capture(pattern: #":([T0-9]{15})"#, group: 1).flatMap({ try? Date.ISO8601FormatStyle.playTime.parse($0) }),
                  let uuid: UUID = decodedString.capture(pattern: #"_([a-f0-9-]{36})$"#, group: 1).flatMap({ UUID(uuidString: $0) })
            else {
                throw SPError.ResponseSerializationFailed
            }
            self.nplnUserId = nplnUserId
            self.playTime = playTime
            self.uuid = uuid
        }

        public init(nplnUserId: String, playTime: Date, uuid: UUID) {
            self.nplnUserId = nplnUserId
            self.playTime = playTime
            self.uuid = uuid
        }

        /// BASE64エンコードしたオリジナルのID
        public var id: String {
            let playTime: String = playTime.formatted(.playTime)
            return "CoopHistoryDetail-u-\(nplnUserId):\(playTime)_\(uuid.uuidString.lowercased())".base64EncodedString
        }
    }
}

fileprivate extension FormatStyle where Self == Date.ISO8601FormatStyle {
    /// 20240531T123456 (UTC)
    static var playTime: Self {
        Date.ISO8601FormatStyle(dateSeparator: .omitted, timeSeparator: .omitted, timeZone: .gmt)
            .year()
            .month()
            .day()
            .time(includingFractionalSeconds: false)
    }
}
