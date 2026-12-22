// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Something a channel showed earlier and still keeps.
nonisolated struct ChannelReplay: Identifiable, Hashable, Sendable {
    let channel: UnifiedChannel
    let title: String
    let url: URL
    private let archive: ChannelArchive
    private let live: URL
    private let start: Date
    private let end: Date
    var id: String { channel.id }
    var duration: TimeInterval { end.timeIntervalSince(start) }

    /// Nil when the channel keeps no archive of those hours.
    init?(title: String, on channel: UnifiedChannel, from start: Date, to end: Date, now: Date = Date()) {
        let end = min(end, now)
        guard let archive = channel.archive, archive.covers(start, now: now), let live = channel.streamURL,
              let url = archive.url(live: live, from: start, to: end, now: now) else { return nil }
        self.channel = channel
        self.title = title
        self.url = url
        (self.archive, self.live, self.start, self.end) = (archive, live, start, end)
    }

    /// The archive opened `offset` seconds in. Providers serve one from its start only, and name that start
    /// to the minute, so a jump opens it again at the minute before. Gives the offset it really opens at.
    func opened(at offset: TimeInterval, now: Date = Date()) -> (url: URL, offset: TimeInterval) {
        let latest = max(0, duration - 60)
        let wanted = start.addingTimeInterval(min(max(0, offset), latest)).timeIntervalSince1970
        let minute = Date(timeIntervalSince1970: (wanted / 60).rounded(.down) * 60)
        guard minute > start, let url = archive.url(live: live, from: minute, to: end, now: now) else { return (url, 0) }
        return (url, minute.timeIntervalSince(start))
    }

    /// Where to open the archive again for a jump. Its minute may be the one already playing, and a jump ahead
    /// must not go back: it takes the next one. Nil when there is no later minute.
    func reopening(forJumpTo target: TimeInterval, from position: TimeInterval, now: Date = Date()) -> TimeInterval? {
        guard target > position else { return target }
        return [target, target + 60].first { opened(at: $0, now: now).offset > position }
    }

    init?(program: UnifiedProgram, on channel: UnifiedChannel, now: Date = Date()) {
        self.init(title: program.displayTitle, on: channel, from: program.startTime, to: program.endTime, now: now)
    }
}
