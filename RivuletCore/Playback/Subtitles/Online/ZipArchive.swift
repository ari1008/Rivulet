// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Compression
import Foundation

/// Reads the files of a small zip in memory. Nothing is written to disk, so a name inside can't lead anywhere.
nonisolated struct ZipArchive {
    struct Entry {
        /// The last part of its path.
        let name: String
        fileprivate let method: UInt16
        fileprivate let packedSize: Int
        fileprivate let size: Int
        fileprivate let offset: Int
    }

    enum Failure: Error { case notAZip, unsupported, tooLarge }

    /// Far more than any subtitle, and too little for a zip bomb to matter.
    static let maxEntryBytes = 32 * 1024 * 1024

    let entries: [Entry]
    private let bytes: [UInt8]

    static func isZip(_ data: Data) -> Bool { data.starts(with: [0x50, 0x4B, 0x03, 0x04]) }

    init(_ data: Data) throws {
        bytes = [UInt8](data)
        guard Self.isZip(data), let end = Self.endRecord(in: bytes) else { throw Failure.notAZip }
        let count = Int(Self.short(bytes, end + 10))
        var position = Int(Self.long(bytes, end + 16))
        var entries: [Entry] = []
        for _ in 0..<count {
            guard position + 46 <= bytes.count, Self.long(bytes, position) == 0x0201_4B50 else { throw Failure.notAZip }
            let nameLength = Int(Self.short(bytes, position + 28))
            let next = position + 46 + nameLength + Int(Self.short(bytes, position + 30)) + Int(Self.short(bytes, position + 32))
            guard next <= bytes.count else { throw Failure.notAZip }
            let raw = bytes[(position + 46)..<(position + 46 + nameLength)]
            let path = String(bytes: raw, encoding: .utf8) ?? String(bytes: raw, encoding: .isoLatin1) ?? ""
            let isEncrypted = Self.short(bytes, position + 8) & 1 != 0
            // macOS adds a "__MACOSX/._name" twin to each file.
            if !path.hasSuffix("/"), !isEncrypted, let name = path.split(separator: "/").last, !name.hasPrefix(".") {
                entries.append(Entry(name: String(name), method: Self.short(bytes, position + 10),
                                     packedSize: Int(Self.long(bytes, position + 20)), size: Int(Self.long(bytes, position + 24)),
                                     offset: Int(Self.long(bytes, position + 42))))
            }
            position = next
        }
        self.entries = entries
    }

    func data(of entry: Entry) throws -> Data {
        guard entry.size <= Self.maxEntryBytes else { throw Failure.tooLarge }
        guard entry.offset + 30 <= bytes.count, Self.long(bytes, entry.offset) == 0x0403_4B50 else { throw Failure.notAZip }
        let start = entry.offset + 30 + Int(Self.short(bytes, entry.offset + 26)) + Int(Self.short(bytes, entry.offset + 28))
        guard start + entry.packedSize <= bytes.count else { throw Failure.notAZip }
        let packed = bytes[start..<(start + entry.packedSize)]
        switch entry.method {
        case 0:
            return Data(packed)
        case 8:
            guard entry.packedSize > 0 else { return Data() }
            // The size in the directory can lie, so the limit is checked on what comes out.
            var inflated = Data()
            let filter = try OutputFilter(.decompress, using: .zlib) { chunk in
                guard let chunk else { return }
                guard inflated.count + chunk.count <= Self.maxEntryBytes else { throw Failure.tooLarge }
                inflated.append(chunk)
            }
            try filter.write(Data(packed))
            try filter.finalize()
            return inflated
        default:
            throw Failure.unsupported
        }
    }

    /// The directory's own record, at the end before a comment of 64 KB at most.
    private static func endRecord(in bytes: [UInt8]) -> Int? {
        guard bytes.count >= 22 else { return nil }
        return stride(from: bytes.count - 22, through: max(0, bytes.count - 22 - 65_535), by: -1)
            .first { long(bytes, $0) == 0x0605_4B50 }
    }

    private static func short(_ bytes: [UInt8], _ at: Int) -> UInt16 { UInt16(bytes[at]) | UInt16(bytes[at + 1]) << 8 }
    private static func long(_ bytes: [UInt8], _ at: Int) -> UInt32 { UInt32(short(bytes, at)) | UInt32(short(bytes, at + 2)) << 16 }
}
