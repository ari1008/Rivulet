// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// One place in the bar on top of the main pages.
struct ShellTopBarItem: Hashable {
    enum Kind: Hashable {
        case home, liveTV, sport
        /// Every library, list and request page. It opens the sidebar, which names them all.
        case library
        case search

        /// The place `tab` belongs to; nil for a page the bar does not lead to, which keeps the sidebar's pill.
        init?(_ tab: SidebarTab) {
            switch tab {
            case .home: self = .home
            case .liveTV, .page(.channels): self = .liveTV
            case .page(.sport): self = .sport
            case .library, .providerLibrary, .playlists, .discover, .watchlist, .favorites, .page(.collections), .page(.requests):
                self = .library
            case .search: self = .search
            case .account, .settings, .nowPlaying, .watchTogether: return nil
            }
        }
    }

    let kind: Kind
    /// Where it goes. For the libraries, the first one of the sidebar.
    let tab: SidebarTab

    var title: String {
        switch kind {
        case .home: String(localized: "Home")
        case .liveTV: String(localized: "Live TV")
        case .sport: String(localized: "Sport")
        case .library: String(localized: "Library")
        case .search: String(localized: "Search")
        }
    }
}

/// Builds the bar from the sidebar's rows, so what the viewer hides there is hidden here too.
enum ShellTopBarModel {
    /// Empty when there is nowhere else to go: the pages then keep the sidebar's pill.
    static func items(from sections: [ShellSidebarSection]) -> [ShellTopBarItem] {
        let tabs = sections.flatMap(\.items).map(\.tab)
        let items = [ShellTopBarItem.Kind.home, .liveTV, .sport, .library, .search].compactMap { kind in
            // The Channels page is part of Live TV, but Live TV itself is where its place leads.
            tabs.first { ShellTopBarItem.Kind($0) == kind && $0 != .page(.channels) }.map { ShellTopBarItem(kind: kind, tab: $0) }
        }
        return items.count > 1 ? items : []
    }

    /// Whether `tab` shows the bar. Search has its own field in the bar's place.
    static func shows(on tab: SidebarTab, items: [ShellTopBarItem]) -> Bool {
        guard let kind = ShellTopBarItem.Kind(tab), kind != .search else { return false }
        return items.contains { $0.kind == kind }
    }
}
