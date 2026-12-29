//
//  CoopWaterLevel.swift
//  Thunder
//
//  Created by tkgstrator on 2023/01/30.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
//
//  Generated automatically by SplatNet3Gen, do not edit.
//

import Foundation

public enum CoopWaterLevel {
    // swiftlint:disable:next type_name
    public enum Id: UndefinedRawRepresentable {
        public typealias RawValue = Int

        public static let allCases: AllCases = [
            .LowTide,
            .NormalTide,
            .HighTide,
        ]

        public var rawValue: RawValue {
            switch self {
            case .LowTide:
                0
            case .NormalTide:
                1
            case .HighTide:
                2
            case let .Undefined(rawValue):
                rawValue
            }
        }

        case LowTide
        case NormalTide
        case HighTide
        case Undefined(RawValue)
    }
}
