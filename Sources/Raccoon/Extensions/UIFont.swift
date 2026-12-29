//
//  UIFont.swift
//  Raccoon
//
//  Created by tkgstrator on 2023/12/30
//  Copyright © 2023 Magi Corporation. All rights reserved.
//

#if canImport(UIKit)
import Foundation
import os
import QuantumLeapLogging
import Thunder
import UIKit

extension UIFont {
    public enum SPFontType: String, CaseIterable {
        case Splatfont1 = "fonts/bundled/ab3ec448c2439eaed33fcf7f31b70b33.woff2"
        case Splatfont2 = "fonts/bundled/da3c7139972a0e4e47dd8de4cacea984.woff2"
        
        /// 解決済みのディスクリプタ。`nil`はまだダウンロードされていないことを表す
        ///
        /// 描画のたびにファイルを読み込まないよう、`reload()`が呼ばれるまで結果を保持する
        private static let cache: OSAllocatedUnfairLock<[SPFontType: UIFontDescriptor?]> = .init(uncheckedState: [:])
        
        /// 保持している結果を破棄し、次回の利用時にファイルから読み込み直す
        static func reload() {
            cache.withLock({ $0.removeAll() })
        }
        
        /// 欠けている文字を補うために使うフォント
        var fontPaths: [String] {
            switch self {
            case .Splatfont1:
                return [
                    "fonts/bundled/ab3ec448c2439eaed33fcf7f31b70b33.woff2",
                    "fonts/bundled/0e12b13c359d4803021dc4e17cecc311.woff2",
                ]
            case .Splatfont2:
                return [
                    "fonts/bundled/da3c7139972a0e4e47dd8de4cacea984.woff2",
                    "fonts/bundled/eb82d017016045bf998cade4dac1ec22.woff2",
                ]
            }
        }
        
        /// フォントがまだダウンロードされていない場合は`nil`
        var cachedDescriptor: UIFontDescriptor? {
            Self.cache.withLockUnchecked({ cache in
                if let descriptor = cache[self] {
                    return descriptor
                }
                let descriptor: UIFontDescriptor? = loadDescriptor()
                cache.updateValue(descriptor, forKey: self)
                return descriptor
            })
        }
        
        private func loadDescriptor() -> UIFontDescriptor? {
            guard let descriptor: UIFontDescriptor = Self.loadDescriptor(path: rawValue) else {
                return nil
            }
            return descriptor
                .addingAttributes([UIFontDescriptor.AttributeName.cascadeList: fontPaths.compactMap({ Self.loadDescriptor(path: $0) })])
                .addingAttributes([UIFontDescriptor.AttributeName.matrix: CGAffineTransform(scaleX: 1.0, y: 1.0)])
        }
        
        private static func loadDescriptor(path: String) -> UIFontDescriptor? {
            let url: URL = AssetCache.directory.appendingPathComponent(path, isDirectory: false)
            guard let descriptor: CTFontDescriptor = (url as CFURL).descriptor else {
                Logger.warning("Could not find \(path) in the asset cache.")
                return nil
            }
            return descriptor as UIFontDescriptor
        }
    }
    
    public convenience init(_ type: SPFontType, size: CGFloat) {
        self.init(descriptor: type.cachedDescriptor ?? .init(), size: size)
    }
}
#endif
