// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Finds stations by name or number among those of a page, which can hold a whole lineup.
nonisolated enum ChannelSearch {
    @concurrent static func sections(_ sections: [ChannelSection], matching query: String) async -> [ChannelSection] {
        sections.compactMap { section in
            guard !Task.isCancelled else { return nil }
            let found = section.stations.filter { matches($0, query) }
            return found.isEmpty ? nil : ChannelSection(scope: section.scope, title: section.title, stations: found)
        }
    }

    private static func matches(_ station: Station, _ query: String) -> Bool {
        station.name.localizedStandardContains(query) || station.channel.name.localizedStandardContains(query)
            || station.channel.channelNumber.map { String($0).hasPrefix(query) } == true
    }
}
