//
//  ByteBuffer.swift
//  MudmouthCore
//
//  Created by tkgstrator on 2022/11/26.
//  Copyright © 2023 Magi, Corporation. All rights reserved.
//

import Foundation
import NIOCore
import zlib

extension ByteBuffer {
    var data: Data {
        withUnsafeReadableBytes({ Data($0) })
    }

    /// gzipで圧縮されていれば展開し、そうでなければそのまま返す
    /// - Parameter maxBytes: 展開後のサイズの上限
    /// - Returns: データが壊れているか、上限を超える場合は`nil`
    func inflated(maxBytes: Int) -> Data? {
        guard readableBytesView.starts(with: [0x1F, 0x8B])
        else {
            return readableBytes <= maxBytes ? data : nil
        }
        return withUnsafeReadableBytes({ Self.gunzip($0, maxBytes: maxBytes) })
    }

    private static func gunzip(_ source: UnsafeRawBufferPointer, maxBytes: Int) -> Data? {
        var stream: z_stream = .init()
        // 16を足すとgzip形式だけを受け付ける
        guard inflateInit2_(&stream, MAX_WBITS + 16, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
        else {
            return nil
        }
        defer {
            inflateEnd(&stream)
        }
        // zlibは入力を書き換えない
        stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: Bytef.self).baseAddress)
        stream.avail_in = uInt(source.count)

        var output: Data = .init()
        var chunk: [UInt8] = .init(repeating: 0, count: 16 * 1_024)
        while true {
            let (status, count): (Int32, Int) = chunk.withUnsafeMutableBufferPointer({ pointer in
                stream.next_out = pointer.baseAddress
                stream.avail_out = uInt(pointer.count)
                let status: Int32 = zlib.inflate(&stream, Z_NO_FLUSH)
                return (status, pointer.count - Int(stream.avail_out))
            })
            guard status == Z_OK || status == Z_STREAM_END, output.count + count <= maxBytes
            else {
                return nil
            }
            output.append(contentsOf: chunk[..<count])
            if status == Z_STREAM_END {
                return output
            }
        }
    }
}
