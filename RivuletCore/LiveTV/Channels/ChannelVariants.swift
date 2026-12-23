// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// The other copies of one station: "TF1 HD" and "TF1 4K" beside "TF1 FHD", whichever
/// folder or source each sits in. Best picture first; the channel itself is included.
nonisolated enum ChannelVariants {
    static func variants(of channel: UnifiedChannel, in channels: [UnifiedChannel]) -> [UnifiedChannel] {
        let name = ChannelName(channel)
        guard !name.station.isEmpty else { return [channel] }
        let copies: [(channel: UnifiedChannel, quality: Int)] = channels.compactMap { candidate in
            let other = ChannelName(candidate)
            guard other.station == name.station, sameCountry(name, channel, other, candidate) else { return nil }
            return (candidate, other.quality?.rawValue ?? -1)
        }
        // A stable order for equal qualities: the lineup's.
        return copies.enumerated()
            .sorted { ($1.element.quality, $0.offset) < ($0.element.quality, $1.offset) }
            .map(\.element.channel)
    }

    /// `variants` off the main actor: every channel's name is read, and a lineup can hold 50,000.
    static func search(for channel: UnifiedChannel, in channels: [UnifiedChannel]) async -> [UnifiedChannel] {
        await Task.detached(priority: .userInitiated) { variants(of: channel, in: channels) }.value
    }

    /// What tells a copy apart in a menu: its quality, then its folder.
    static func label(for channel: UnifiedChannel) -> (title: String, folder: String?) {
        (ChannelName(channel.providerName).quality?.label ?? String(localized: "Standard"), LiveGroupOrder.trimmed(channel.groupTitle))
    }

    /// Two countries can use one station name, so countries that are both known must agree.
    private static func sameCountry(_ name: ChannelName, _ channel: UnifiedChannel,
                                    _ other: ChannelName, _ candidate: UnifiedChannel) -> Bool {
        guard let mine = country(name, channel), let theirs = country(other, candidate) else { return true }
        return mine == theirs
    }

    private static func country(_ name: ChannelName, _ channel: UnifiedChannel) -> String? {
        name.country ?? channel.tvgId.flatMap(ChannelName.country(ofGuideId:))
    }
}
