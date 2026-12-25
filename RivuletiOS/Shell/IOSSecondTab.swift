// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The page after Home: Discover by default, or any library, picked in Account > Library.
enum IOSSecondTab {
    static let key = "iosSecondTab"
    /// The picked library's name and symbol, shown while it loads at launch.
    static let titleKey = "iosSecondTabTitle"
    static let iconKey = "iosSecondTabIcon"
    static let discover = "discover"
    static let watchlist = "watchlist"

    /// The library's tab value, the same as its iPad sidebar tab.
    static func id(_ library: MediaLibrary) -> String { "library:\(library.providerID)|\(library.id)" }

    static func icon(_ library: MediaLibrary, isMusic: Bool) -> String { isMusic ? "music.note" : library.iosIcon }
}

/// The second page, wherever it shows: in its tab, or behind one of Home's chips on an iPhone.
struct IOSSecondTabPage: View {
    let showsAccount: Bool
    @EnvironmentObject private var browse: BrowseStore
    @EnvironmentObject private var plex: PlexSession
    @ObservedObject private var music = MusicLibraries.shared
    @AppStorage(IOSSecondTab.key) private var picked = IOSSecondTab.discover
    @AppStorage(IOSSecondTab.titleKey) private var storedTitle = ""
    @AppStorage(IOSSecondTab.iconKey) private var storedIcon = ""

    private var state: IOSSecondTabState {
        IOSSecondTabState(picked: picked, storedTitle: storedTitle, storedIcon: storedIcon, browse: browse, music: music, isPlexSignedIn: plex.isSignedIn)
    }

    var body: some View {
        let state = state
        if let library = state.library {
            if state.isMusic {
                IOSMusicLibraryPage(library: library, showsAccount: showsAccount)
            } else {
                IOSLibraryPage(library: library, showsAccount: showsAccount)
            }
        } else if state.isWaiting {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if state.isWatchlist {
            IOSWatchlistView(showsAccount: showsAccount)
        } else {
            IOSDiscoverView()
        }
    }
}

/// What the second page is, from the setting and the libraries loaded so far.
@MainActor
struct IOSSecondTabState {
    /// The library picked, once loaded and not hidden.
    let library: MediaLibrary?
    let isMusic: Bool
    /// The library picked has not loaded yet; once every server has answered without it, Discover returns.
    let isWaiting: Bool
    /// The Watchlist picked, with Plex signed in.
    let isWatchlist: Bool
    /// There is a page to show. TMDB's rows are offered with Plex signed in, as on tvOS.
    let isOffered: Bool
    let title: String
    let icon: String

    init(picked: String, storedTitle: String, storedIcon: String, browse: BrowseStore, music: MusicLibraries, isPlexSignedIn: Bool) {
        let wantsLibrary = picked != IOSSecondTab.discover && picked != IOSSecondTab.watchlist
        let musicLibraries = browse.shownMusic(music.libraries)
        func name(_ library: MediaLibrary) -> String { browse.labels.title(library.title, providerID: library.providerID) }
        if wantsLibrary {
            let libraries = browse.shownLibraries + musicLibraries
            // The selected Plex server's id can be a hash of its URL, which changes with the URL:
            // the library's own id and name still find it.
            let libraryID = picked.split(separator: "|").last.map(String.init)
            library = libraries.first { IOSSecondTab.id($0) == picked } ?? libraries.first { $0.id == libraryID && name($0) == storedTitle }
        } else {
            library = nil
        }
        isMusic = library.map(musicLibraries.contains) ?? false
        isWaiting = wantsLibrary && library == nil && !browse.hasEveryLibrary(music)
        isWatchlist = picked == IOSSecondTab.watchlist && isPlexSignedIn
        isOffered = library != nil || isWaiting || isPlexSignedIn
        if let library {
            (title, icon) = (name(library), IOSSecondTab.icon(library, isMusic: isMusic))
        } else {
            let other = isWatchlist ? String(localized: "Watchlist") : String(localized: "Discover")
            title = isWaiting && !storedTitle.isEmpty ? storedTitle : other
            icon = isWaiting && !storedIcon.isEmpty ? storedIcon : isWatchlist ? "bookmark" : "sparkles"
        }
    }
}

extension BrowseStore {
    /// Every server, music included, has answered at least once.
    func hasEveryLibrary(_ music: MusicLibraries) -> Bool {
        hasRefreshed && !isLoadingContent && !isLoadingOtherServers && (music.hasLoaded || !hasServers)
    }
}
