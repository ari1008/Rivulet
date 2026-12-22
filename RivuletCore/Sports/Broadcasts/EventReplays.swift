// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// The channels an event can be watched again on.
nonisolated enum EventReplays {
    @MainActor
    static func find(for event: SportEvent, broadcasts: [Broadcast]) async -> [ChannelReplay] {
        let logged = BroadcastLog.shared.entry(for: event.id)
        let channels = LiveTVDataStore.shared.channels
        return await Task.detached { replays(of: event, broadcasts: broadcasts, logged: logged, channels: channels) }.value
    }

    /// `broadcasts` come from the guide while it still lists the event, `logged` from the log after that.
    /// A copy of the station that keeps an archive stands in for one that does not.
    static func replays(of event: SportEvent, broadcasts: [Broadcast], logged: BroadcastLog.Entry?,
                        channels: [UnifiedChannel], now: Date = Date()) -> [ChannelReplay] {
        guard event.start < now else { return [] }
        var shown = broadcasts.map { ($0.channel, $0.program.startTime, $0.program.endTime) }
        if shown.isEmpty, let logged {
            shown = channels.filter { logged.channelIds.contains($0.id) }.map { ($0, logged.start, logged.end) }
        }
        return shown.compactMap { channel, start, end in
            let copies = channel.archive == nil ? ChannelVariants.variants(of: channel, in: channels) : [channel]
            return copies.lazy.compactMap {
                ChannelReplay(title: event.name, on: $0, from: start, to: end, now: now)
            }.first
        }
    }
}
