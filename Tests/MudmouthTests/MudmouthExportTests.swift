//
//  MudmouthExportTests.swift
//  MudmouthTests
//
//  Created by tkgstrator on 2026/12/29.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

import Mudmouth
import XCTest

/// `MudmouthCore`を直接importしなくても、公開されている型を利用できること
internal final class MudmouthExportTests: XCTestCase {
    func testCoreIsReexported() {
        XCTAssertEqual(MITMServer.defaultPort, 6_836)
        XCTAssertTrue(MITMServer.defaultAllowedHosts.contains("api.lp1.av5ja.srv.nintendo.net"))
        XCTAssertEqual(SPError.Unauthorized.title, "Unauthorized")
        XCTAssertNotNil(MMError.NotFound.errorDescription)
        let decodable: any Decodable.Type = Configuration.self
        XCTAssertTrue(decodable == Configuration.self)
    }
}
