//
//  MudmouthLocalizationTests.swift
//  MudmouthTests
//
//  Created by tkgstrator on 2026/12/30.
//  Copyright © 2026 Magi, Corporation. All rights reserved.
//

@testable import Mudmouth
@testable import MudmouthCore
import NetworkExtension
import XCTest

internal final class MudmouthLocalizationTests: XCTestCase {
    private static let allKeys: [String] = [
        "mudmouth.action.install",
        "mudmouth.action.connect",
        "mudmouth.action.disconnect",
        "mudmouth.action.connecting",
        "mudmouth.action.disconnecting",
        "mudmouth.action.reasserting",
        "mudmouth.warning.title",
        "mudmouth.warning.regenerate_message",
        "mudmouth.warning.cancel",
        "mudmouth.warning.ok",
        "mudmouth.toast.success",
        "mudmouth.error.not_found",
        "mudmouth.error.permission_denied",
        "mudmouth.error.invalid_certificate",
        "mudmouth.error.server_unavailable",
    ]

    private static let allLocales: [String] = [
        "de",
        "en",
        "en-GB",
        "es",
        "es-MX",
        "fr",
        "fr-CA",
        "it",
        "ja",
        "ko",
        "nl",
        "ru",
        "zh-Hans",
        "zh-Hant",
    ]

    func testAllKeysResolveInEnglishAndJapanese() {
        for locale in ["en", "ja"] {
            for key in Self.allKeys {
                let value = MudmouthL10n.localizedString(key, localeIdentifier: locale)
                XCTAssertFalse(value.isEmpty, "Empty value for key '\(key)' in locale '\(locale)'")
                XCTAssertNotEqual(value, key, "Key '\(key)' fell back to raw key in locale '\(locale)'")
            }
        }
    }

    func testAllKeysResolveAcrossAllShippedLocales() {
        for locale in Self.allLocales {
            for key in Self.allKeys {
                let value = MudmouthL10n.localizedString(key, localeIdentifier: locale)
                XCTAssertFalse(value.isEmpty, "Empty value for key '\(key)' in locale '\(locale)'")
                XCTAssertNotEqual(value, key, "Key '\(key)' fell back to raw key in locale '\(locale)'")
            }
        }
    }

    func testJapaneseStringsDifferFromEnglish() {
        let identicalKeys: Set = ["mudmouth.warning.ok"]

        for key in Self.allKeys where !identicalKeys.contains(key) {
            let enValue = MudmouthL10n.localizedString(key, localeIdentifier: "en")
            let jaValue = MudmouthL10n.localizedString(key, localeIdentifier: "ja")
            XCTAssertNotEqual(jaValue, enValue, "Japanese translation for '\(key)' should differ from English")
        }

        XCTAssertEqual(MudmouthL10n.localizedString("mudmouth.action.install", localeIdentifier: "ja"), "インストール")
        XCTAssertEqual(MudmouthL10n.localizedString("mudmouth.action.connect", localeIdentifier: "ja"), "接続")
        XCTAssertEqual(MudmouthL10n.localizedString("mudmouth.action.disconnect", localeIdentifier: "ja"), "切断")
        XCTAssertEqual(MudmouthL10n.localizedString("mudmouth.toast.success", localeIdentifier: "ja"), "更新しました")
    }

    func testErrorsAndVPNStatusResolveThroughMudmouthL10n() {
        XCTAssertEqual(MMError.NotGranted.errorDescription, MudmouthL10n.string("mudmouth.error.permission_denied"))
        XCTAssertEqual(MMError.NotFound.errorDescription, MudmouthL10n.string("mudmouth.error.not_found"))
        XCTAssertEqual(MMError.ServerUnavailable.errorDescription, MudmouthL10n.string("mudmouth.error.server_unavailable"))

        XCTAssertEqual(NEVPNStatus.invalid.action, MudmouthL10n.string("mudmouth.action.connect"))
        XCTAssertEqual(NEVPNStatus.disconnected.action, MudmouthL10n.string("mudmouth.action.connect"))
        XCTAssertEqual(NEVPNStatus.connected.action, MudmouthL10n.string("mudmouth.action.disconnect"))
        XCTAssertEqual(NEVPNStatus.connecting.action, MudmouthL10n.string("mudmouth.action.connecting"))
        XCTAssertEqual(NEVPNStatus.disconnecting.action, MudmouthL10n.string("mudmouth.action.disconnecting"))
        XCTAssertEqual(NEVPNStatus.reasserting.action, MudmouthL10n.string("mudmouth.action.reasserting"))

        XCTAssertTrue(NEVPNStatus.connecting.isProcessing)
        XCTAssertTrue(NEVPNStatus.disconnecting.isProcessing)
        XCTAssertTrue(NEVPNStatus.reasserting.isProcessing)
        XCTAssertFalse(NEVPNStatus.connected.isProcessing)
        XCTAssertFalse(NEVPNStatus.disconnected.isProcessing)
    }
}
