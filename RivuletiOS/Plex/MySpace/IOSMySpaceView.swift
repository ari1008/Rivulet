// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import SwiftUI

/// Everything the viewer has, one chip for each part: films and series of every server and subscription, their list,
/// recordings, collections, downloads, and the libraries as each server lists them.
struct IOSMySpaceView: View {
    static let sectionKey = "iosMySpaceSection"

    @AppStorage(Self.sectionKey) private var section = MySpaceSection.films
    @Environment(\.openLibrary) private var openLibrary
    @EnvironmentObject private var browse: BrowseStore
    @EnvironmentObject private var plex: PlexSession
    @AppStorage("showFavoritesTab") private var showFavorites = false
    @ObservedObject private var iptv = IPTVLibraries.shared
    @ObservedObject private var liveTV = MySpaceLiveTV.shared

    private var sections: [MySpaceSection] {
        MySpaceSection.sections(MySpaceSection.Offer(
            kinds: Set((browse.shownLibraries + iptv.libraries).map(\.kind)), hasWatchlist: plex.isSignedIn,
            hasFavorites: showFavorites && browse.offersFavorites, hasLiveTV: liveTV.isInUse,
            hasCollections: !browse.collectionLibraries.isEmpty, hasRequests: SeerrSession.shared.isSignedIn))
    }

    var body: some View {
        let sections = sections
        // A part gone (signed out, still loading) leaves the first in its place, and comes back with it.
        let shown = sections.contains(section) ? section : sections.first ?? .downloads
        VStack(spacing: 0) {
            IOSChipBar(values: sections, selection: shown, title: \.title) { section = $0 }.padding(.bottom, 4)
            page(shown)
                .environment(\.isPagePart, true)
                .scrollContentBackground(.hidden)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(AppTheme.background)
        .navigationTitle("My Space")
        .toolbarTitleDisplayMode(.inlineLarge)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .scrollEdgeEffectHidden(true, for: .top)
        .toolbar { IOSAccountToolbarItem() }
        .libraryRoutes()
    }

    @ViewBuilder
    private func page(_ section: MySpaceSection) -> some View {
        switch section {
        case .films: IOSAllTitlesView(kind: .movies).id(section)
        case .series: IOSAllTitlesView(kind: .shows).id(section)
        case .myList: IOSWatchlistView()
        case .favorites: IOSFavoritesView()
        case .recordings: IOSLiveRecordingsView()
        case .collections: IOSCollectionsView()
        case .downloads: IOSDownloadsView()
        case .requests: IOSRequestsView()
        case .libraries: IOSPlexLibrariesView(selection: Binding(get: { nil }, set: { if let picked = $0 { openLibrary(picked) } }))
        }
    }
}

/// Whether a television source is in use, and nothing else of its store: that one changes many times while a guide loads.
@MainActor
final class MySpaceLiveTV: ObservableObject {
    static let shared = MySpaceLiveTV()
    @Published private(set) var isInUse = false

    private init() {
        LiveTVDataStore.shared.$sources.map { !$0.isEmpty }.removeDuplicates().assign(to: &$isInUse)
    }
}
