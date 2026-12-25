// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// A long JSON list, read a few hundred elements at a time: 200,000 films as Foundation objects take several hundred
/// megabytes at once.
nonisolated enum JSONPieces {
    /// What `transform` makes of each object of the list, or nil when `data` is not a whole list.
    static func map<Value>(_ data: Data, perPiece: Int = 500, _ transform: ([String: Any]) -> Value?) -> [Value]? {
        guard let pieces = pieces(of: data, perPiece: perPiece) else { return nil }
        var values: [Value] = []
        for piece in pieces {
            let isRead = autoreleasepool {
                let list = Data("[".utf8) + data.dropFirst(piece.lowerBound).prefix(piece.count) + Data("]".utf8)
                guard let objects = try? JSONSerialization.jsonObject(with: list) as? [Any] else { return false }
                values += objects.compactMap { ($0 as? [String: Any]).flatMap(transform) }
                return true
            }
            guard isRead else { return nil }
        }
        return values
    }

    /// Where to cut: at commas between the list's own elements. Offsets count from the start of `data`.
    private static func pieces(of data: Data, perPiece: Int) -> [Range<Int>]? {
        data.withUnsafeBytes { bytes in
            guard let opening = bytes.firstIndex(of: UInt8(ascii: "[")),
                  bytes[..<opening].allSatisfy({ [0xEF, 0xBB, 0xBF, 0x20, 0x09, 0x0A, 0x0D].contains($0) }) else { return nil }
            var pieces: [Range<Int>] = []
            var start = opening + 1, held = 0, depth = 0
            var isText = false, isEscaped = false
            for index in opening..<bytes.count {
                let byte = bytes[index]
                if isText {
                    if isEscaped { isEscaped = false } else if byte == UInt8(ascii: "\\") { isEscaped = true } else if byte == UInt8(ascii: "\"") { isText = false }
                    continue
                }
                switch byte {
                case UInt8(ascii: "\""): isText = true
                case UInt8(ascii: "["), UInt8(ascii: "{"): depth += 1
                case UInt8(ascii: "]"), UInt8(ascii: "}"):
                    depth -= 1
                    if depth == 0 { return pieces + [start..<index] }
                case UInt8(ascii: ",") where depth == 1:
                    held += 1
                    if held == perPiece {
                        pieces.append(start..<index)
                        start = index + 1
                        held = 0
                    }
                default: break
                }
            }
            return nil
        }
    }
}
