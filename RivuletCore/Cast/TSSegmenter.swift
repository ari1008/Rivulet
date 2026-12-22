// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Cuts a live MPEG-TS stream into HLS segments. An IPTV channel is one endless stream, which a Cast
/// device can't open; the same bytes in short files with a playlist, it can.
nonisolated struct TSSegmenter {
    struct Segment: Equatable, Sendable {
        let number: Int
        let duration: TimeInterval
        let data: Data
        /// The stream was joined again before this segment, so its clock jumps.
        let isDiscontinuous: Bool
    }

    static let packetSize = 188
    private static let syncByte: UInt8 = 0x47
    /// Long enough for few requests, short enough to start quickly. A cut waits for the next key frame.
    private let target: TimeInterval
    /// A stream that marks no key frame is still cut, so that something plays.
    private let longest: TimeInterval

    private var pending = Data()
    private var current = Data()
    private var tables = Data()
    private var programmeMapPID: Int?
    private var videoPID: Int?
    private var startTime: TimeInterval?
    private var lastTime: TimeInterval?
    private var nextNumber = 0
    private var isDiscontinuous = false
    /// The video's stream type in the programme map: 0x1B is H.264.
    private(set) var videoType: UInt8?

    init(target: TimeInterval = 4, longest: TimeInterval = 12) {
        self.target = target
        self.longest = longest
    }

    /// H.264 is the only video a Cast device reads from this container.
    var isUnsupportedVideo: Bool { videoType.map { $0 != 0x1B } ?? false }

    /// The segments `data` completes.
    mutating func append(_ data: Data) -> [Segment] {
        pending.append(data)
        var done: [Segment] = []
        var offset = pending.startIndex
        while pending.endIndex - offset >= Self.packetSize {
            guard pending[offset] == Self.syncByte else {
                offset += 1
                continue
            }
            if let segment = take(Array(pending[offset..<offset + Self.packetSize])) { done.append(segment) }
            offset += Self.packetSize
        }
        pending = Data(pending[offset...])
        return done
    }

    /// The source was opened again: what follows starts a new segment on a new clock.
    mutating func restart() {
        pending = Data()
        current = Data()
        startTime = nil
        lastTime = nil
        isDiscontinuous = nextNumber > 0
    }

    // MARK: - Packets

    private mutating func take(_ packet: [UInt8]) -> Segment? {
        let pid = Int(packet[1] & 0x1F) << 8 | Int(packet[2])
        let startsUnit = packet[1] & 0x40 != 0
        let hasAdaptation = packet[3] & 0x20 != 0
        let payloadStart = 4 + (hasAdaptation ? Int(packet[4]) + 1 : 0)
        let payload = packet[3] & 0x10 != 0 && payloadStart < packet.count ? packet[payloadStart...] : []

        if pid == 0, startsUnit {
            programmeMapPID = Self.programmeMapPID(in: payload) ?? programmeMapPID
            tables = Data(packet)
        } else if pid == programmeMapPID, startsUnit {
            readProgrammeMap(payload)
            tables = tables.prefix(Self.packetSize) + Data(packet)
        }

        var finished: Segment?
        if pid == videoPID, startsUnit, let time = Self.presentationTime(in: payload) {
            let isKeyFrame = hasAdaptation && packet[4] > 0 && packet[5] & 0x40 != 0 || Self.startsKeyFrame(payload)
            finished = cut(at: time, isKeyFrame: isKeyFrame)
        }
        // Bytes before the first key frame could not be shown.
        if startTime != nil { current.append(contentsOf: packet) }
        return finished
    }

    private mutating func cut(at time: TimeInterval, isKeyFrame: Bool) -> Segment? {
        guard let start = startTime else {
            if isKeyFrame { open(at: time) }
            return nil
        }
        defer { lastTime = time }
        let length = time - start
        // The clock went back or jumped: close what there is at its last sane length.
        guard length >= 0, length < longest * 3 else {
            let segment = close(length: max((lastTime ?? start) - start, 0.1))
            isDiscontinuous = true
            open(at: time)
            return segment
        }
        // Frame times are rounded, so a key frame due at the target may read a hair early.
        guard isKeyFrame && length >= target - 0.05 || length >= longest else { return nil }
        let segment = close(length: length)
        open(at: time)
        return segment
    }

    private mutating func open(at time: TimeInterval) {
        startTime = time
        lastTime = time
        // Each segment has to open with the tables that say what is in it.
        current = tables
    }

    private mutating func close(length: TimeInterval) -> Segment {
        defer {
            nextNumber += 1
            isDiscontinuous = false
        }
        return Segment(number: nextNumber, duration: length, data: current, isDiscontinuous: isDiscontinuous)
    }

    // MARK: - Tables

    /// The table after the pointer that precedes it, without its checksum.
    private static func section(_ payload: ArraySlice<UInt8>) -> [UInt8]? {
        guard let pointer = payload.first else { return nil }
        let table = Array(payload.dropFirst(1 + Int(pointer)))
        guard table.count > 3 else { return nil }
        let length = 3 + (Int(table[1] & 0x0F) << 8 | Int(table[2]))
        return Array(table.prefix(max(0, min(length, table.count + 4) - 4)))
    }

    private static func programmeMapPID(in payload: ArraySlice<UInt8>) -> Int? {
        guard let table = section(payload), table.first == 0 else { return nil }
        var entry = 8
        while entry + 4 <= table.count {
            // Programme 0 is the network's own table.
            if table[entry] != 0 || table[entry + 1] != 0 { return Int(table[entry + 2] & 0x1F) << 8 | Int(table[entry + 3]) }
            entry += 4
        }
        return nil
    }

    private mutating func readProgrammeMap(_ payload: ArraySlice<UInt8>) {
        let videoTypes: Set<UInt8> = [0x01, 0x02, 0x10, 0x1B, 0x24]
        guard let table = Self.section(payload), table.first == 2, table.count > 12 else { return }
        var entry = 12 + (Int(table[10] & 0x0F) << 8 | Int(table[11]))
        while entry + 5 <= table.count {
            if videoTypes.contains(table[entry]) {
                videoType = table[entry]
                videoPID = Int(table[entry + 1] & 0x1F) << 8 | Int(table[entry + 2])
                return
            }
            entry += 5 + (Int(table[entry + 3] & 0x0F) << 8 | Int(table[entry + 4]))
        }
    }

    // MARK: - Frames

    /// The time a frame is shown at, in seconds, from the header in front of it.
    private static func presentationTime(in payload: ArraySlice<UInt8>) -> TimeInterval? {
        let bytes = Array(payload.prefix(14))
        guard bytes.count == 14, bytes[0] == 0, bytes[1] == 0, bytes[2] == 1, bytes[7] & 0x80 != 0 else { return nil }
        let ticks = UInt64(bytes[9] & 0x0E) << 29 | UInt64(bytes[10]) << 22 | UInt64(bytes[11] & 0xFE) << 14
            | UInt64(bytes[12]) << 7 | UInt64(bytes[13]) >> 1
        return TimeInterval(ticks) / 90_000
    }

    /// Many IPTV sources never set the key-frame flag. The parameters an H.264 key frame needs come right before it.
    private static func startsKeyFrame(_ payload: ArraySlice<UInt8>) -> Bool {
        let bytes = Array(payload)
        guard bytes.count > 9 else { return false }
        var index = 9 + Int(bytes[8])
        while index + 3 < bytes.count {
            if bytes[index] == 0, bytes[index + 1] == 0, bytes[index + 2] == 1 {
                let type = bytes[index + 3] & 0x1F
                if type == 7 || type == 5 { return true }
            }
            index += 1
        }
        return false
    }
}
