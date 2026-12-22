// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Tells MPEG transport stream video from the error page a provider can send in its place.
nonisolated enum TransportStream {
    /// How much of the start `isRecognized` needs.
    static let headLength = packetLength * packets

    private static let packetLength = 188
    private static let packets = 4
    private static let syncByte: UInt8 = 0x47

    /// Every packet starts with the same byte. An archive can be cut inside a packet, so the first may come late.
    static func isRecognized(_ head: some Collection<UInt8>) -> Bool {
        let bytes = Array(head)
        return (0..<packetLength).contains { offset in
            let starts = stride(from: offset, to: bytes.count, by: packetLength)
            return bytes.count >= headLength && starts.allSatisfy { bytes[$0] == syncByte }
        }
    }
}
