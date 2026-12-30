//
//  NEVPNStatus.swift
//  Starlight
//
//  Created by devonly on 2022/11/26.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
//

import Foundation
import NetworkExtension

extension NEVPNStatus {
    var isProcessing: Bool {
        self == .connecting || self == .disconnecting
    }
}

extension NEVPNStatus: CustomStringConvertible {
    public var description: String {
        switch self {
        case .invalid:
            "Invalid"
        case .disconnected:
            "Disconnected"
        case .connecting:
            "Connecting"
        case .connected:
            "Connected"
        case .reasserting:
            "Reasserting"
        case .disconnecting:
            "Disconnecting"
        @unknown default:
            "Unknown"
        }
    }

    var action: String {
        switch self {
        case .invalid, .disconnected:
            "Connect"
        case .connected:
            "Disconnect"
        default:
            description
        }
    }
}
