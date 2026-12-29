//
//  JSONEncoder.swift
//  Firebolt
//
//  Created by tkgstrator on 2021/11/20.
//  Copyright © 2021 Magi, Corporation. All rights reserved.
//

import Foundation

extension JSONEncoder {
    public convenience init(dateEncodingStrategy: JSONEncoder.DateEncodingStrategy) {
        self.init()
        self.dateEncodingStrategy = dateEncodingStrategy
    }
}

extension JSONEncoder.DateEncodingStrategy {
    /// 1970-01-01T00:00:00.000Z
    /// 1970-01-01T00:00:00.000+00:00
    public static let atom: Self = custom {
        // ISO8601FormatStyleはミリ秒未満を切り捨てるので、浮動小数点の誤差で1ms小さくならないように丸めておく
        let milliseconds: Double = ($0.timeIntervalSince1970 * 1_000).rounded()
        let date: Date = .init(timeIntervalSince1970: (milliseconds + 0.1) / 1_000)
        var container = $1.singleValueContainer()
        try container.encode(date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }
}
