// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// The parts of an HLS playlist a recording needs.
nonisolated enum HLSPlaylist: Equatable {
    struct Segment: Equatable {
        let sequence: Int
        let url: URL
    }

    struct Media: Equatable {
        var targetDuration: TimeInterval = 6
        /// The header file fragmented MP4 segments need first.
        var initialization: URL?
        var segments: [Segment] = []
        var isEncrypted = false
        var hasEnded = false
    }

    case media(Media)
    /// The streams a master playlist offers, best first.
    case master([URL])

    /// Nil when the text is not a playlist.
    init?(_ text: String, at base: URL) {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.first?.hasPrefix("#EXTM3U") == true else { return nil }
        self = lines.contains { $0.hasPrefix("#EXT-X-STREAM-INF") } ? Self.master(lines, base) : Self.media(lines, base)
    }

    private static func master(_ lines: [String], _ base: URL) -> HLSPlaylist {
        var streams: [(url: URL, bandwidth: Int)] = []
        var bandwidth: Int?
        for line in lines {
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                bandwidth = attribute("BANDWIDTH", in: line).flatMap(Int.init) ?? 0
            } else if !line.hasPrefix("#"), let current = bandwidth, let url = URL(string: line, relativeTo: base) {
                streams.append((url.absoluteURL, current))
                bandwidth = nil
            }
        }
        return .master(streams.sorted { $0.bandwidth > $1.bandwidth }.map(\.url))
    }

    private static func media(_ lines: [String], _ base: URL) -> HLSPlaylist {
        var media = Media()
        var sequence = 0
        for line in lines {
            if let value = value(of: "#EXT-X-MEDIA-SEQUENCE:", in: line).flatMap(Int.init) {
                sequence = value
            } else if let value = value(of: "#EXT-X-TARGETDURATION:", in: line).flatMap(TimeInterval.init) {
                media.targetDuration = value
            } else if line.hasPrefix("#EXT-X-MAP:") {
                media.initialization = attribute("URI", in: line).flatMap { URL(string: $0, relativeTo: base)?.absoluteURL }
            } else if line.hasPrefix("#EXT-X-KEY:") {
                media.isEncrypted = attribute("METHOD", in: line) != "NONE"
            } else if line.hasPrefix("#EXT-X-ENDLIST") {
                media.hasEnded = true
            } else if !line.isEmpty, !line.hasPrefix("#"), let url = URL(string: line, relativeTo: base) {
                media.segments.append(Segment(sequence: sequence, url: url.absoluteURL))
                sequence += 1
            }
        }
        return .media(media)
    }

    private static func value(of tag: String, in line: String) -> String? {
        line.hasPrefix(tag) ? String(line.dropFirst(tag.count)) : nil
    }

    /// `NAME=value` or `NAME="value"` in a tag's attribute list.
    private static func attribute(_ name: String, in line: String) -> String? {
        guard let match = line.range(of: "(?<=[:,])\(name)=(\"[^\"]*\"|[^,]*)", options: .regularExpression) else { return nil }
        return line[match].dropFirst(name.count + 1).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }
}
