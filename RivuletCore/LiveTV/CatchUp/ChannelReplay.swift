// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Something a channel showed earlier and still keeps.
nonisolated struct ChannelReplay: Identifiable, Hashable, Sendable {
    let channel: UnifiedChannel
    let title: String
    let url: URL
    var id: String { channel.id }

    /// Nil when the channel keeps no archive of those hours.
    init?(title: String, on channel: UnifiedChannel, from start: Date, to end: Date, now: Date = Date()) {
        guard let archive = channel.archive, archive.covers(start, now: now), let live = channel.streamURL,
              let url = archive.url(live: live, from: start, to: min(end, now), now: now) else { return nil }
        self.channel = channel
        self.title = title
        self.url = url
    }

    init?(program: UnifiedProgram, on channel: UnifiedChannel, now: Date = Date()) {
        self.init(title: program.displayTitle, on: channel, from: program.startTime, to: program.endTime, now: now)
    }
}
