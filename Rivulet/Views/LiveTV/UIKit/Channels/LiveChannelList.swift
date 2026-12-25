// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// What the list of the Live TV page holds, laid out off the main thread: a page can be a whole lineup.
nonisolated struct LiveChannelList: Equatable, Sendable {
    var sections: [ChannelSection] = []

    /// The featured programme is a line of its own on top. `sourceId` keeps one source's channels.
    @concurrent static func build(_ sections: [ChannelSection], featured: UnifiedChannel?, sourceId: String?) async -> LiveChannelList {
        LiveChannelList(sections, featured: featured, sourceId: sourceId)
    }

    init() {}

    init(_ sections: [ChannelSection], featured: UnifiedChannel?, sourceId: String?) {
        let own = sourceId.map { id in sections.compactMap { $0.narrowed(to: id) } } ?? sections
        let first = featured.flatMap { channel in
            ChannelSection(scope: .whatsOn, title: String(localized: "Featured"), stations: [Station(channel)]).narrowed(to: sourceId ?? channel.sourceId)
        }
        self.sections = [first].compactMap(\.self) + own
    }

    var isEmpty: Bool { sections.isEmpty }

    subscript(_ indexPath: IndexPath) -> Station? {
        guard sections.indices.contains(indexPath.section) else { return nil }
        let stations = sections[indexPath.section].stations
        return stations.indices.contains(indexPath.item) ? stations[indexPath.item] : nil
    }

    /// Where a station went once the list changed: in the section it was in, else wherever it is.
    func indexPath(of station: Station, in scope: LiveTVScope) -> IndexPath? {
        let own = sections.indices.filter { sections[$0].scope == scope }
        return (own + sections.indices.filter { sections[$0].scope != scope }).lazy.compactMap { section in
            sections[section].stations.firstIndex { $0.id == station.id }.map { IndexPath(item: $0, section: section) }
        }.first
    }
}

private extension ChannelSection {
    /// Nil when nothing of it comes from the source.
    nonisolated func narrowed(to sourceId: String) -> ChannelSection? {
        let own = stations.compactMap { station -> Station? in
            let copies = station.copies.filter { $0.sourceId == sourceId }
            guard copies.count < station.copies.count else { return station }
            return copies.isEmpty ? nil : Station(id: station.id, name: station.name, copies: copies, logos: station.logos)
        }
        return own.isEmpty ? nil : ChannelSection(scope: scope, title: title, stations: own)
    }
}
