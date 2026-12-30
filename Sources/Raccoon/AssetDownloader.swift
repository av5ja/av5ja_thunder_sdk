//
//  AssetDownloader.swift
//  Raccoon
//
//  Copyright © 2024 Magi Corporation. All rights reserved.
//

import Foundation
import QuantumLeapCore

/// アセットをダウンロードして保存する
internal struct AssetDownloader: Sendable {
    enum DownloadError: Error, Equatable, LocalizedError {
        case unsafePath(URL)
        case unacceptableStatus(Int, URL)
        case unacceptableContent(URL)

        var errorDescription: String? {
            switch self {
            case let .unsafePath(url):
                "Unsafe asset path: \(url)"
            case let .unacceptableStatus(statusCode, url):
                "Unexpected HTTP status \(statusCode): \(url)"
            case let .unacceptableContent(url):
                "Unexpected content: \(url)"
            }
        }
    }

    struct Failure: Sendable {
        let url: URL
        let error: any Error
    }

    /// 同時にダウンロードする最大数
    static let maxConcurrentDownloads: Int = 6

    /// 保存先のルートフォルダ
    let directory: URL
    let session: URLSession

    init(directory: URL, session: URLSession = Self.defaultSession) {
        self.directory = directory
        self.session = session
    }

    private static let defaultSession: URLSession = {
        // 保存先は自前で管理するので、ディスクキャッシュを持たない設定を使う
        let configuration: URLSessionConfiguration = .ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        configuration.httpMaximumConnectionsPerHost = maxConcurrentDownloads
        return .init(configuration: configuration)
    }()

    /// ステータスコードが200のレスポンスの中身を返す
    func data(from url: URL) async throws -> Data {
        try await response(from: url).data
    }

    /// 未取得のアセットをダウンロードして保存する
    ///
    /// 一部が失敗しても残りのダウンロードは継続する
    /// - Returns: 失敗したアセット
    /// - Throws: キャンセルされた場合のみ`CancellationError`
    func store(_ urls: [URL]) async throws -> [Failure] {
        var failures: [Failure] = []
        var destinations: Set<URL> = []
        var pending: [(url: URL, destination: URL)] = []
        for url in urls {
            guard let destination: URL = url.assetFileURL(in: directory) else {
                failures.append(.init(url: url, error: DownloadError.unsafePath(url)))
                continue
            }
            // 保存先が同じURLや保存済みのファイルは、中身を読み込まずに除外する
            if destinations.insert(destination).inserted, !FileManager.default.fileExists(atPath: destination.path) {
                pending.append((url, destination))
            }
        }

        var iterator = pending.makeIterator()
        try await withThrowingTaskGroup(of: Failure?.self, body: { group in
            func addNext() {
                guard let (url, destination) = iterator.next() else {
                    return
                }
                group.addTask(priority: .utility, operation: {
                    do {
                        try await download(url, to: destination)
                        return nil
                    } catch {
                        try Task.checkCancellation()
                        return .init(url: url, error: error)
                    }
                })
            }

            (0 ..< Self.maxConcurrentDownloads).forEach { _ in addNext() }
            while let failure = try await group.next() {
                if let failure {
                    failures.append(failure)
                }
                addNext()
            }
        })
        return failures
    }

    /// 保存済みでなければデータを書き込む
    func store(_ data: Data, path: String) throws {
        let destination: URL = directory.appendingPathComponent(path, isDirectory: false)
        if !FileManager.default.fileExists(atPath: destination.path) {
            try write(data, to: destination)
        }
    }

    private func download(_ url: URL, to destination: URL) async throws {
        let (data, mimeType) = try await response(from: url)
        // 存在しないアセットに対して200でHTMLを返すサーバーがあるため、保存すると再取得されなくなってしまう
        guard !data.isEmpty, mimeType != "text/html", !Self.isHTMLBody(data) else {
            throw DownloadError.unacceptableContent(url)
        }
        try Task.checkCancellation()
        try write(data, to: destination)
    }

    private func response(from url: URL) async throws -> (data: Data, mimeType: String?) {
        let (data, response) = try await session.data(from: url)
        guard let response: HTTPURLResponse = response as? HTTPURLResponse else {
            throw DownloadError.unacceptableContent(url)
        }
        guard response.statusCode == 200 else {
            throw DownloadError.unacceptableStatus(response.statusCode, url)
        }
        return (data, response.mimeType)
    }

    /// 保存先フォルダ自体がバックアップの対象外なので、ファイルごとの設定は不要
    private func write(_ data: Data, to destination: URL) throws {
        try AtomicFileWriter().write(data, to: destination, options: .init(durability: .none))
    }

    private static func isHTMLBody(_ data: Data) -> Bool {
        // 先頭128バイト境界でマルチバイト文字が途切れても判定できるよう非failableなUTF-8デコードを使う
        // swiftlint:disable:next optional_data_string_conversion
        var prefix: String = .init(decoding: data.prefix(128), as: UTF8.self)
        while prefix.hasPrefix("\u{FEFF}") {
            prefix.removeFirst()
        }
        let normalized: String = prefix.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.hasPrefix("<!doctype html") || normalized.hasPrefix("<html")
    }
}
