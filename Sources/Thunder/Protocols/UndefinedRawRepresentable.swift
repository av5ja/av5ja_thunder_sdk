//
//  UndefinedRawRepresentable.swift
//  SP3HashKey
//
//  Created by tkgstrator on 2024/02/24.
//  Copyright @ 2023 Magi, Corporation. All rights reserved.
//
//  Generated automatically by SplatNet3Gen, do not edit.
//

import Foundation

public protocol UndefinedRawRepresentable: RawRepresentable, CaseIterable, Comparable, Hashable, Codable, Identifiable, Equatable where RawValue: Hashable, AllCases.Index == Int {
    static func Undefined(_ value: RawValue) -> Self

    var id: RawValue { get }
    var index: Self.AllCases.Index? { get }
}

public extension UndefinedRawRepresentable {
    var id: RawValue { rawValue }

    init(rawValue: RawValue) {
        self = CaseLookupTable<Self>.shared[rawValue]?.value ?? .Undefined(rawValue)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue == rhs.rawValue
    }

    var index: Self.AllCases.Index? {
        CaseLookupTable<Self>.shared[rawValue]?.index
    }
}
