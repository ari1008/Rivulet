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
    case list(id: String)
    case folder(ChannelFolder)
}

/// Channels under one heading in the guide.
nonisolated struct ChannelSection: Equatable, Sendable {
    /// Nil when the page's own title already says what this is.
    let title: String?
    let channels: [UnifiedChannel]
}

nonisolated enum LiveTVPage {
    /// The guide's sections for `scope`. Empty sections are left out.
    static func sections(for scope: LiveTVScope, catalog: ChannelCatalog, favorites: [UnifiedChannel],
                         lists: [ChannelList], pins: [PinnedCollection]) -> [ChannelSection] {
        let sections: [ChannelSection] = switch scope {
        case .whatsOn: []
        case .allChannels: [ChannelSection(title: nil, channels: catalog.channels)]
        case .list(let id): [ChannelSection(title: nil, channels: channels(inList: id, of: lists, catalog))]
        case .folder(let folder): [ChannelSection(title: nil, channels: catalog.channels(in: folder))]
        case .mine:
            [ChannelSection(title: String(localized: "Favorite Channels"), channels: favorites)] + pins.map { pin in
                switch pin {
                case .list(let id):
                    ChannelSection(title: lists.first { $0.id == id }?.name, channels: channels(inList: id, of: lists, catalog))
                case .folder(let folder):
                    ChannelSection(title: folder.title, channels: catalog.channels(in: folder))
                }
            }
        }
        return sections.filter { !$0.channels.isEmpty }
    }

    private static func channels(inList id: String, of lists: [ChannelList], _ catalog: ChannelCatalog) -> [UnifiedChannel] {
        catalog.channels(withIds: lists.first { $0.id == id }?.channelIds ?? [])
    }
}
