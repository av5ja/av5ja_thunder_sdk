//
//  ConnectAuthority.swift
//  MudmouthCore
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import Foundation

/// CONNECTリクエストの接続先(`host:port`)
internal struct ConnectAuthority: Equatable {
    let host: String
    let port: Int

    init(host: String, port: Int) {
        self.host = host
        self.port = port
    }

    /// `host:port`または`[IPv6]:port`以外は`nil`
    init?(_ authority: String) {
        let host: Substring
        let port: Substring
        if authority.hasPrefix("[") {
            guard let end: String.Index = authority.firstIndex(of: "]")
            else {
                return nil
            }
            let rest: Substring = authority[authority.index(after: end)...]
            guard rest.hasPrefix(":")
            else {
                return nil
            }
            host = authority[authority.index(after: authority.startIndex) ..< end]
            port = rest.dropFirst()
        } else {
            let components: [Substring] = authority.split(separator: ":", omittingEmptySubsequences: false)
            guard components.count == 2
            else {
                return nil
            }
            host = components[0]
            port = components[1]
        }
        // `Int`は符号付きの文字列も受け付けるので数字だけに制限する
        guard !host.isEmpty,
              port.utf8.allSatisfy({ (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains($0) }),
              let portNumber: Int = .init(port),
              (1 ... 65_535).contains(portNumber)
        else {
            return nil
        }
        self.host = host.lowercased()
        self.port = portNumber
    }
}
