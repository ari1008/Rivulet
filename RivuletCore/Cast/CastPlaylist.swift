// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The playlists the relay hands to the TV.
nonisolated enum CastPlaylist {
    /// What the TV may still ask for, against what it is told about.
    static let listed = 6

    static func live(_ segments: [TSSegmenter.Segment]) -> String {
        let shown = segments.suffix(listed)
        let longest = shown.map(\.duration).max() ?? 4
        var lines = ["#EXTM3U", "#EXT-X-VERSION:3", "#EXT-X-TARGETDURATION:\(Int(longest.rounded(.up)))",
                     "#EXT-X-MEDIA-SEQUENCE:\(shown.first?.number ?? 0)"]
        for segment in shown {
            if segment.isDiscontinuous { lines.append("#EXT-X-DISCONTINUITY") }
            lines.append(String(format: "#EXTINF:%.3f,", locale: Locale(identifier: "en_US_POSIX"), segment.duration))
            lines.append("segment-\(segment.number).ts")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A provider's playlist with every address in it, on its own line or in a tag's `URI`, passed through `relay`.
    static func rewriting(_ text: String, from base: URL, relay: (URL) -> String) -> String {
        func relayed(_ address: String) -> String {
            URL(string: address, relativeTo: base).map { relay($0.absoluteURL) } ?? address
        }
        return text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { raw -> String in
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("#") else { return line.isEmpty ? line : relayed(line) }
            guard let start = line.range(of: "URI=\""),
                  let end = line[start.upperBound...].firstIndex(of: "\"") else { return line }
            return line[..<start.upperBound] + relayed(String(line[start.upperBound..<end])) + line[end...]
        }.joined(separator: "\n")
    }
}
