// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The latest films of the television subscriptions, apart from the servers' own. Nothing while there are none.
struct IOSHomeIPTVRow: View {
    @ObservedObject private var iptv = IPTVLibraries.shared
    @ObservedObject private var adults = AdultLock.shared
    @EnvironmentObject private var browse: BrowseStore
    @StateObject private var model = MergedTitlesModel()

    private var libraries: [MediaLibrary] { iptv.libraries.filter { $0.kind == .movies } }

    var body: some View {
        VStack(spacing: 0) {
            if !libraries.isEmpty, !model.titles.isEmpty {
                IOSPlexRail(title: String(localized: "Movies from Your IPTV"), kind: .poster, items: Array(model.titles.prefix(HomeFeed.railLimit))) {
                    IOSPlexPosterCard(item: $0, width: $1)
                }
            }
        }
        .onAppear(perform: show)
        .onChange(of: request, show)
    }

    private var request: MergedTitlesModel.Request { browse.titleList(libraries, sort: .addedAtDesc, shield: adults.shield) }

    private func show() { model.show(request, catalog: browse.catalog, provider: browse.provider(for:)) }
}
