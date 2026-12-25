// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The page of one line of the Library list.
struct IOSLibrarySelectionPage: View {
    let selection: IOSLibrarySelection
    /// Only a tab root shows the avatar; the page beside the Library list does not.
    var showsAccount = false

    var body: some View {
        switch selection {
        case .space: IOSMySpaceView()
        case .downloads: IOSDownloadsView(showsAccount: showsAccount)
        case .favorites: IOSFavoritesView(showsAccount: showsAccount)
        case .watchlist: IOSWatchlistView(showsAccount: showsAccount)
        case .collections: IOSCollectionsView(showsAccount: showsAccount)
        case .requests: IOSRequestsView(showsAccount: showsAccount)
        case .iptv: IOSIPTVLibraryView(showsAccount: showsAccount)
        case .library(let library): IOSLibraryPage(library: library, showsAccount: showsAccount)
        case .music(let library): IOSMusicLibraryPage(library: library, showsAccount: showsAccount)
        case .playlists(let providerID): IOSPlexPlaylistsView(providerID: providerID, showsAccount: showsAccount)
        }
    }
}

/// A line of the Library list pushed on a stack. Not the selection itself: beside the list, a link to that one selects.
struct IOSLibraryRoute: Hashable {
    let selection: IOSLibrarySelection
}

extension View {
    /// Registers `IOSLibraryRoute`, once at the root of a stack that pushes it.
    func libraryRoutes() -> some View {
        navigationDestination(for: IOSLibraryRoute.self) { IOSLibrarySelectionPage(selection: $0.selection).iosPlexActionHost() }
    }
}
