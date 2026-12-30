//
//  NEVPNStatus.swift
//  Starlight
//
//  Created by devonly on 2022/11/26.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
//

import Foundation
import MudmouthCore
import NetworkExtension

extension NEVPNStatus {
    var isProcessing: Bool {
        self == .connecting || self == .disconnecting || self == .reasserting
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
            MudmouthL10n.string("mudmouth.action.connect")
        case .connected:
            MudmouthL10n.string("mudmouth.action.disconnect")
        case .connecting:
            MudmouthL10n.string("mudmouth.action.connecting")
        case .disconnecting:
            MudmouthL10n.string("mudmouth.action.disconnecting")
        case .reasserting:
            MudmouthL10n.string("mudmouth.action.reasserting")
        @unknown default:
            MudmouthL10n.string("mudmouth.action.connect")
        }
    }
}
