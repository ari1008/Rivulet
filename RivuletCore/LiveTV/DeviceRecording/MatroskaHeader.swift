// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The little read from the start of a Matroska file: that it is one, and how long it plays.
nonisolated enum MatroskaHeader {
    /// Enough of the file for `duration`: the recorder's own tool writes it in the first few hundred bytes.
    static let headLength = 8192

    private static let ebml: UInt64 = 0x1A45DFA3
    private static let segment: UInt64 = 0x18538067
    private static let info: UInt64 = 0x1549A966
    private static let timestampScale: UInt64 = 0x2AD7B1
    private static let durationId: UInt64 = 0x4489

    static func isRecognized(_ head: some Collection<UInt8>) -> Bool {
        head.starts(with: [0x1A, 0x45, 0xDF, 0xA3])
    }

    /// Seconds. Nil when the start of the file doesn't say.
    static func duration(in head: some Collection<UInt8>) -> TimeInterval? {
        let bytes = Array(head)
        guard isRecognized(bytes) else { return nil }
        var position = 0
        var scale: Double = 1_000_000
        var length: Double?
        while let element = element(in: bytes, at: position) {
            switch element.id {
            case segment, info:
                // Looked into rather than over.
                position = element.start
                continue
            case timestampScale:
                scale = Double(number(bytes, element) ?? 1_000_000)
            case durationId:
                guard let raw = number(bytes, element) else { return nil }
                length = element.size == 4 ? Double(Float(bitPattern: UInt32(raw))) : Double(bitPattern: raw)
            default: break
            }
            guard let size = element.size, size <= bytes.count - element.start else { break }
            position = element.start + size
        }
        guard let seconds = length.map({ $0 * scale / 1_000_000_000 }), seconds.isFinite, seconds > 0 else { return nil }
        return seconds
    }

    /// `size` is nil when the file leaves it open, or it is past counting.
    private static func element(in bytes: [UInt8], at position: Int) -> (id: UInt64, size: Int?, start: Int)? {
        guard let id = variable(bytes, at: position, keepsMarker: true),
              let size = variable(bytes, at: position + id.length, keepsMarker: false) else { return nil }
        let isOpen = size.value == (1 << (7 * UInt64(size.length))) - 1
        return (id.value, isOpen ? nil : Int(exactly: size.value), position + id.length + size.length)
    }

    /// The zeros before the first one bit tell how many bytes follow.
    private static func variable(_ bytes: [UInt8], at position: Int, keepsMarker: Bool) -> (value: UInt64, length: Int)? {
        guard position < bytes.count, bytes[position] != 0 else { return nil }
        let length = bytes[position].leadingZeroBitCount + 1
        guard position + length <= bytes.count else { return nil }
        let first = keepsMarker ? bytes[position] : bytes[position] & (0xFF >> UInt8(length))
        return (bytes[(position + 1)..<(position + length)].reduce(UInt64(first)) { $0 << 8 | UInt64($1) }, length)
    }

    private static func number(_ bytes: [UInt8], _ element: (id: UInt64, size: Int?, start: Int)) -> UInt64? {
        guard let size = element.size, (1...8).contains(size), size <= bytes.count - element.start else { return nil }
        guard element.id != durationId || size == 4 || size == 8 else { return nil }
        return bytes[element.start..<(element.start + size)].reduce(0) { $0 << 8 | UInt64($1) }
    }
}
