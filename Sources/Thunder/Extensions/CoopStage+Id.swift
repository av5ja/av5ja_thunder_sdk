//
//  CoopStage+Id.swift
//  Thunder
//
//  Created by tkgstrator on 2024/05/05.
//  Copyright © 2024 Magi, Corporation. All rights reserved.
//
//  Generated automatically by SplatNet3Gen, do not edit.
//

import Foundation

public extension CoopStage {
    // swiftlint:disable:next type_name
    enum Id: UndefinedRawRepresentable, HashKey {
        public typealias RawValue = Int

        public static let allCases: [CoopStage.Id] = [
            .Carousel,
            .District,
            .Factory,
            .Section,
            .Shakedent,
            .Shakehighway,
            .Shakelift,
            .Shakerail,
            .Shakeship,
            .Shakespiral,
            .Shakeup,
            .Temple,
            .Tutorial,
            .Unknown,
            .Upland,
            .Manbou,
        ]

        public var isBigRun: Bool {
            rawValue >= 100
        }

        public static let regular: [CoopStage.Id] = [
            .Shakedent,
            .Shakehighway,
            .Shakelift,
            .Shakerail,
            .Shakeship,
            .Shakespiral,
            .Shakeup,
        ]

        public static let bigRun: [CoopStage.Id] = [
            .Carousel,
            .District,
            .Factory,
            .Section,
            .Temple,
            .Tutorial,
            .Unknown,
            .Upland,
            .Manbou,
        ]

        public var rawValue: RawValue {
            switch self {
            case .Carousel:
                100
            case .District:
                106
            case .Factory:
                104
            case .Section:
                105
            case .Manbou:
                107
            case .Shakedent:
                7
            case .Shakehighway:
                8
            case .Shakelift:
                4
            case .Shakerail:
                9
            case .Shakeship:
                6
            case .Shakespiral:
                2
            case .Shakeup:
                1
            case .Temple:
                103
            case .Tutorial:
                0
            case .Unknown:
                -999
            case .Upland:
                102
            case let .Undefined(rawValue):
                rawValue
            }
        }

        case Carousel
        case District
        case Factory
        case Section
        case Shakedent
        case Shakehighway
        case Shakelift
        case Shakerail
        case Shakeship
        case Shakespiral
        case Shakeup
        case Temple
        case Tutorial
        case Unknown
        case Upland
        case Manbou
        case Undefined(RawValue)
    }
}
