//
//  Raccoon.swift
//  Raccoon
//
//  Created by tkgstrator on 2023/12/30
//  Copyright © 2023 Magi Corporation. All rights reserved.
//

import CoreText
import Foundation
import QuantumLeapLogging
import Thunder
#if canImport(UIKit)
import UIKit
#endif

/// SplatNet2, SplatNet3からアセットデータを取得する
public enum Raccoon {
    private static let downloader: AssetDownloader = .init(directory: AssetCache.directory)
    
    /// 初期設定
    ///
    /// 未取得のアセットをダウンロードする。失敗したアセットはログに出力し、次回の呼び出しで再取得する
    public static func configure() async {
        do {
            try await fetchSplatNet()
            try await fetchThirdParty()
        } catch {
            Logger.error("Failed to fetch assets: \(error.localizedDescription)")
        }
        #if canImport(UIKit)
        // 新しくダウンロードしたフォントを使えるようにする
        UIFont.SPFontType.reload()
        #endif
    }
    
    #if canImport(UIKit)
    /// ダウンロード済みのフォントを登録する
    public static func registerFontDescriptors() async {
        UIFont.SPFontType.reload()
        let descriptors: [UIFontDescriptor] = UIFont.SPFontType.allCases.compactMap(\.cachedDescriptor)
        guard !descriptors.isEmpty else {
            Logger.warning("Splatoon fonts have not been downloaded yet.")
            return
        }
        if await !CTFontManagerRegisterFontDescriptors(descriptors as CFArray, .process, true) {
            Logger.warning("Some font descriptors could not be registered.")
        }
    }
    #endif
    
    /// 指定されたアセットをダウンロードする
    ///
    /// 保存済みのアセットは取得しない
    /// - Throws: 全てのダウンロードを試みたあとで、失敗したものがあれば最初のエラー
    public static func fetch(urls: [URL]) async throws {
        if let failure = try await downloader.store(urls).first {
            throw failure.error
        }
    }
    
    /// SpletNet3からJavaScriptとCSSの最新のハッシュ値を取得
    /// - Returns: ハッシュ値
    private static func getHash() async throws -> Hash {
        // swiftlint:disable:next force_unwrapping
        let url: URL = .init(string: "https://api.lp1.av5ja.srv.nintendo.net/")!
        let fallback: Hash = .init(js: "06c4deaf", css: "21288b21")
        do {
            let stringValue: String = .init(bytes: try await downloader.data(from: url), encoding: .utf8) ?? ""
            guard let js: String = stringValue.capture(pattern: #"/static/js/main.([a-f0-9]{8}).js"#, group: 1),
                  let css: String = stringValue.capture(pattern: #"/static/css/main.([a-f0-9]{8}).css"#, group: 1)
            else {
                return fallback
            }
            Logger.info("JS: \(js), CSS: \(css)")
            return .init(js: js, css: css)
        } catch {
            try Task.checkCancellation()
            Logger.warning("Failed to fetch the latest hash: \(error.localizedDescription)")
            return fallback
        }
    }
    
    /// SplatNet2とSplatNet3のJavaScriptとCSSに含まれるアセットを取得する
    private static func fetchSplatNet() async throws {
        Logger.info("Fetch asset info from SplatNet2/3.")
        for url in try await getHash().urls {
            do {
                guard let stringValue: String = .init(bytes: try await downloader.data(from: url), encoding: .utf8) else {
                    continue
                }
                try storeEmbeddedImages(in: stringValue, url: url)
                // SVG/PNGの画像を全て取得して保存する
                // static/media
                let assetURLs: [URL] =
                stringValue.capture(pattern: #"static/media/[\w\-\/.]*"#)
                    .compactMap({ .init(string: "https://api.lp1.av5ja.srv.nintendo.net/\($0)") })
                + stringValue.capture(pattern: #"[\w]*/bundled/[\w\-\/.]*"#)
                    .compactMap({ .init(string: "https://app.splatoon2.nintendo.net/\($0)") })
                let failures: [AssetDownloader.Failure] = try await downloader.store(assetURLs)
                report(failures, of: assetURLs.count, label: "[SVG/PNG] Static/Media in \(url)")
            } catch {
                // 取得できないページがあっても、残りのページの取得は継続する
                try Task.checkCancellation()
                Logger.error("\(url): \(error.localizedDescription)")
            }
        }
    }
    
    /// Base64形式の画像を全て取得して保存する
    ///
    /// Base64形式のデータはファイル名がないので、MD5の値を暫定的に割り当てる
    private static func storeEmbeddedImages(in stringValue: String, url: URL) throws {
        // data:image/png;base64
        let pattern: String = #"data:image/png;base64,([\w\/\+=]*)"#
        let dataSet: [Data] = stringValue.capture(pattern: pattern)
            .compactMap({ $0.capture(pattern: pattern, group: 1) })
            .compactMap({ Data(base64Encoded: $0, options: .ignoreUnknownCharacters) })
        Logger.info("[Base64] Image/PNG: \(dataSet.count) in \(url)")
        for data in dataSet {
            try downloader.store(data, path: "static/media/\(data.hash(.MD5)).png")
        }
    }
    
    /// 外部ウェブサイトからアセット情報を取得する
    private static func fetchThirdParty() async throws {
        // swiftlint:disable:next force_unwrapping
        let url: URL = .init(string: "https://av5ja-dev.lemonandchan.workers.dev/v1/resources")!
        let assetURLs: [URL] = try JSONDecoder().decode([URL].self, from: try await downloader.data(from: url))
        let failures: [AssetDownloader.Failure] = try await downloader.store(assetURLs)
        report(failures, of: assetURLs.count, label: "ThirdParty")
    }
    
    private static func report(_ failures: [AssetDownloader.Failure], of count: Int, label: String) {
        Logger.info("\(label): \(count - failures.count)/\(count)")
        for failure in failures {
            Logger.warning("\(failure.url): \(failure.error.localizedDescription)")
        }
    }
}

extension Raccoon {
    private struct Hash {
        let js: String
        let css: String
        
        var urls: [URL] {
            [
                "https://api.lp1.av5ja.srv.nintendo.net/static/js/main.\(js).js",
                "https://api.lp1.av5ja.srv.nintendo.net/static/css/main.\(css).css",
                "https://app.splatoon2.nintendo.net/css/83f9f64eae6e00dea3bf00db5ae7359b.css",
                "https://app.splatoon2.nintendo.net/js/257b7712fa290ac5b7a5.js",
            ].compactMap({ .init(string: $0) })
        }
    }
}
