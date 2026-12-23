// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Where a viewer is among the channels they leaf through: the page a channel was opened from,
/// or else the folder it is filed in. The last channel is followed by the first.
nonisolated struct ChannelSurf: Sendable {
    private let channels: [UnifiedChannel]
    private var index: Int

    /// `page` is what the viewer saw around `channel`. `lineup` is every channel, to find its folder in.
    init(from channel: UnifiedChannel, on page: [UnifiedChannel] = [], in lineup: [UnifiedChannel]) {
        let around = page.contains { $0.id == channel.id } ? page : lineup.filter {
            $0.sourceId == channel.sourceId && $0.groupTitle == channel.groupTitle
        }
        // A page of several lists can show a channel twice, which would send the viewer round in circles.
        var seen = Set<String>()
        channels = around.filter { seen.insert($0.id).inserted }
        index = channels.firstIndex { $0.id == channel.id } ?? 0
    }

    /// Moves to the next or previous station. The other copies of the one just left are passed over.
    /// `isPassed` are channels to leave out. Nil when there is nothing else to show.
    mutating func step(forward: Bool, passing isPassed: (UnifiedChannel) -> Bool = { _ in false }) -> UnifiedChannel? {
        guard channels.indices.contains(index) else { return nil }
        let left = ChannelName(channels[index]).station
        for distance in 1..<max(channels.count, 1) {
            let place = (index + (forward ? distance : channels.count - distance)) % channels.count
            guard left.isEmpty || ChannelName(channels[place]).station != left, !isPassed(channels[place]) else { continue }
            index = place
            return channels[place]
        }
        return nil
    }

    /// The viewer picked `channel` some other way. False when it is not among these channels.
    mutating func move(to channel: UnifiedChannel) -> Bool {
        guard let place = channels.firstIndex(where: { $0.id == channel.id }) else { return false }
        index = place
        return true
    }
}
