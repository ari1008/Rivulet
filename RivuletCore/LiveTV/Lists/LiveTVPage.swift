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
    case list(id: String)
    case folder(ChannelFolder)
}

/// Channels under one heading in the guide.
nonisolated struct ChannelSection: Equatable, Sendable {
    /// Nil on a page with nothing to tell apart.
    let title: String?
    let channels: [UnifiedChannel]
}

nonisolated enum LiveTVPage {
    /// The guide's sections for `scope`. Empty sections are left out.
    static func sections(for scope: LiveTVScope, catalog: ChannelCatalog, favorites: [UnifiedChannel],
                         lists: [ChannelList], pins: [PinnedCollection]) -> [ChannelSection] {
        let sections: [ChannelSection] = switch scope {
        case .whatsOn, .countries: []
        case .allChannels: [ChannelSection(title: nil, channels: catalog.channels)]
        case .list(let id): [section(.list(id: id), catalog, lists)]
        case .folder(let folder): [section(.folder(folder), catalog, lists)]
        case .mine:
            [ChannelSection(title: String(localized: "Favorite Channels"), channels: favorites)] + pins.map { section($0, catalog, lists) }
        }
        return sections.filter { !$0.channels.isEmpty }
    }

    /// Each section's title, by the index of its first channel once the sections are laid end to end.
    static func headings(of sections: [ChannelSection]) -> [Int: String] {
        var headings: [Int: String] = [:]
        var row = 0
        for section in sections {
            headings[row] = section.title
            row += section.channels.count
        }
        return headings
    }

    /// The sections' channels end to end. A page of one section hands over the list it holds, so telling that
    /// nothing changed does not walk 50,000 channels.
    static func channels(of sections: [ChannelSection]) -> [UnifiedChannel] {
        sections.count == 1 ? sections[0].channels : sections.flatMap(\.channels)
    }

    private static func section(_ collection: PinnedCollection, _ catalog: ChannelCatalog, _ lists: [ChannelList]) -> ChannelSection {
        switch collection {
        case .list(let id):
            let list = lists.first { $0.id == id }
            return ChannelSection(title: list?.name, channels: catalog.channels(withIds: list?.channelIds ?? []))
        case .folder(let folder):
            return ChannelSection(title: folder.title, channels: catalog.channels(in: folder))
        }
    }
}
