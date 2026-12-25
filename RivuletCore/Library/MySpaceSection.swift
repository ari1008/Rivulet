// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The parts of My Space: everything the viewer has, wherever it comes from.
nonisolated enum MySpaceSection: String, CaseIterable, Identifiable, Sendable {
    case films, series, myList, favorites, recordings, collections, downloads, requests, libraries

    var id: Self { self }

    var title: String {
        switch self {
        case .films: String(localized: "Movies")
        case .series: String(localized: "TV Shows")
        case .myList: String(localized: "My List")
        case .favorites: String(localized: "Favorites")
        case .recordings: String(localized: "Recordings")
        case .collections: String(localized: "Collections")
        case .downloads: String(localized: "Downloads")
        case .requests: String(localized: "Requests")
        case .libraries: String(localized: "Libraries")
        }
    }

    /// What the viewer's servers, subscriptions and settings give.
    struct Offer: Equatable, Sendable {
        var kinds: Set<MediaLibrary.LibraryKind> = []
        var hasWatchlist = false
        var hasFavorites = false
        var hasLiveTV = false
        var hasCollections = false
        var hasRequests = false
    }

    static func sections(_ offer: Offer) -> [MySpaceSection] {
        allCases.filter { section in
            switch section {
            case .films: offer.kinds.contains(.movies)
            case .series: offer.kinds.contains(.shows)
            case .myList: offer.hasWatchlist
            case .favorites: offer.hasFavorites
            case .recordings: offer.hasLiveTV
            case .collections: offer.hasCollections
            case .downloads, .libraries: true
            case .requests: offer.hasRequests
            }
        }
    }
}

/// The two sides of films and series: the viewer's own servers, and their television subscriptions.
nonisolated enum TitleOrigin: String, CaseIterable, Sendable {
    case servers, iptv

    /// "Plex and Emby" for the servers in use.
    func title(servers: [MediaProviderKind]) -> String {
        switch self {
        case .servers:
            servers.reduce(into: [String]()) { if !$0.contains($1.displayName) { $0.append($1.displayName) } }.formatted(.list(type: .and))
        case .iptv: MediaProviderKind.iptv.displayName
        }
    }
}
