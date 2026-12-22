// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Finds where a channel's recordings can be fetched from. Providers announce archives they don't have,
/// so each candidate is asked for a minute of the recent past before a recording relies on it.
enum ArchiveCheck {
    private static let candidates = 3
    private static let age: TimeInterval = 3600

    /// The channel itself, or the best copy of the station whose archive answers. Nil: record it live.
    static func source(for channel: UnifiedChannel, in channels: [UnifiedChannel], now: Date = Date(),
                       answers: (URLRequest) async -> Bool = answers) async -> UnifiedChannel? {
        let span = DateInterval(start: now.addingTimeInterval(-age), duration: 60)
        for copy in channel.archiveCopies(in: channels).prefix(candidates) {
            if let request = copy.archiveRequest(for: span, now: now), await answers(request) { return copy }
        }
        return nil
    }

    /// Whether video comes back. Reads only its start.
    static func answers(_ request: URLRequest) async -> Bool {
        var request = request
        request.timeoutInterval = 15
        guard let (bytes, response) = try? await URLSession.shared.bytes(for: request) else { return false }
        defer { bytes.task.cancel() }
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else { return false }
        let head = try? await bytes.prefix(TransportStream.headLength).reduce(into: [UInt8]()) { $0.append($1) }
        return TransportStream.isRecognized(head ?? [])
    }
}

extension UnifiedChannel {
    /// Whether the channel announces an archive that comes as one file.
    private nonisolated var announcesArchive: Bool {
        archive != nil && streamURL.map { $0.pathExtension.lowercased() != "m3u8" } == true
    }

    /// The copies of the station that announce an archive, this channel first.
    nonisolated func archiveCopies(in channels: [UnifiedChannel]) -> [UnifiedChannel] {
        let copies = ChannelVariants.variants(of: self, in: channels).filter { $0.announcesArchive && $0.id != id }
        return announcesArchive ? [self] + copies : copies
    }

    /// What to ask the archive for `span`. Nil when it doesn't reach that far.
    func archiveRequest(for span: DateInterval, now: Date) -> URLRequest? {
        guard let replay = ChannelReplay(title: name, on: self, from: span.start, to: span.end, now: max(span.end, now)) else { return nil }
        var request = URLRequest(url: replay.url)
        LiveTVClientIdentity.streamHeaders(for: self).forEach { request.setValue($1, forHTTPHeaderField: $0) }
        return request
    }
}
