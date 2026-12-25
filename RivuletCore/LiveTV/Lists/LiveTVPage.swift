// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// What the Live TV page shows, picked in its menu.
nonisolated enum LiveTVScope: Hashable, Sendable {
    /// Favorite channels, then the pinned lists and folders.
    case mine
    /// Rows of what is on now.
    case whatsOn
    case allChannels
    /// Every station once, by country.
    case countries
    /// One country's stations, by `CountryLineup.Country.id`.
    case country(id: String)
    case list(id: String)
    case folder(ChannelFolder)
}

/// Channels under one heading.
nonisolated struct ChannelSection: Identifiable, Equatable, Sendable {
    /// The page that holds these channels alone.
    let scope: LiveTVScope
    /// Nil on a page with nothing to tell apart.
    let title: String?
    let stations: [Station]

    var id: LiveTVScope { scope }
    var channels: [UnifiedChannel] { stations.map(\.channel) }
}

nonisolated enum LiveTVPage {
    /// The sections of `scope`. Empty sections are left out.
    static func sections(for scope: LiveTVScope, catalog: ChannelCatalog, favorites: [UnifiedChannel],
                         lists: [ChannelList], pins: [PinnedCollection], lineup: CountryLineup? = nil) -> [ChannelSection] {
        let sections: [ChannelSection] = switch scope {
        case .whatsOn, .countries: []
        case .allChannels: [ChannelSection(scope: scope, title: nil, stations: catalog.channels.map(Station.init))]
        case .country(let id):
            [ChannelSection(scope: scope, title: nil, stations: lineup?.countries.first { $0.id == id }?.stations ?? [])]
        case .list(let id): [section(.list(id: id), catalog, lists)]
        case .folder(let folder): [section(.folder(folder), catalog, lists)]
        case .mine:
            [ChannelSection(scope: scope, title: String(localized: "My Channels"), stations: favorites.map(Station.init))] + pins.map { section($0, catalog, lists) }
        }
        return sections.filter { !$0.stations.isEmpty }
    }

    /// Each section's title, by the index of its first channel once the sections are laid end to end.
    static func headings(of sections: [ChannelSection]) -> [Int: String] {
        var headings: [Int: String] = [:]
        var row = 0
        for section in sections {
            headings[row] = section.title
            row += section.stations.count
        }
        return headings
    }

    /// The sections' channels end to end. It walks them all: `LiveTVPageModel.Page` keeps the answer.
    static func channels(of sections: [ChannelSection]) -> [UnifiedChannel] { sections.flatMap(\.channels) }

    private static func section(_ collection: PinnedCollection, _ catalog: ChannelCatalog, _ lists: [ChannelList]) -> ChannelSection {
        switch collection {
        case .list(let id):
            let list = lists.first { $0.id == id }
            return ChannelSection(scope: .list(id: id), title: list?.name,
                                  stations: catalog.channels(withIds: list?.channelIds ?? []).map(Station.init))
        case .folder(let folder):
            return ChannelSection(scope: .folder(folder), title: folder.title, stations: catalog.channels(in: folder).map(Station.init))
        }
    }
}
