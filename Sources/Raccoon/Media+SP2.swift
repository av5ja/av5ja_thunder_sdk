//
//  Media+SP2.swift
//  Raccoon
//
//  Created by tkgstrator on 2023/12/30
//  Copyright © 2023 Magi Corporation. All rights reserved.
//

import Foundation
import Thunder

public extension Media.SP2 {
    enum WOFF: String, StaticMedia {
        public var path: String {
            "fonts/bundled"
        }

        case Splatfont1 = "0e12b13c359d4803021dc4e17cecc311.woff2"
        case Splatfont2 = "eb82d017016045bf998cade4dac1ec22.woff2"
    }

    enum PNG: RawRepresentable, StaticMedia {
        public typealias RawValue = String

        public var path: String {
            "images/bundled"
        }

        case GolenIkura
        //            case Ikura = "78f61aacb1fbb50f345cdf3016aa309e.png"
        case Ikura
        case Refresh
        case Rescue(Species)
        case Death(Species)

        public static let allCases: [Media.SP2.PNG] = [
            .Ikura,
            .GolenIkura,
            .Refresh,
            .Rescue(.Inkling),
            .Rescue(.Octoling),
            .Death(.Inkling),
            .Death(.Octoling),
        ]

        public var rawValue: String {
            switch self {
            case .GolenIkura:
                "3aa6fb4ec1534196ede450667c1183dc.png"
            case .Ikura:
                "efe826cfd1d44d19153f08e19f6caa2a.png"
            case .Refresh:
                "50732dded088309dfb8f436f3885e782.png"
            case let .Rescue(value):
                switch value {
                case .Inkling:
                    "c003ffe0a5580e4c8b1bc9df1e0a30d2.png"
                default:
                    "76f0143bbd579054410f1de8445f9dd4.png"
                }
            case let .Death(value):
                switch value {
                case .Inkling:
                    "5d447dcfcb3b0c31ffb2efca58a6e799.png"
                default:
                    "fa7045022d3183caac60f7f129bce8ec.png"
                }
            }
        }
    }
}
