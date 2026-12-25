// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The viewer's own page: the featured programme, then their channels, live sport and the evening.
struct IOSLiveHomeView: View {
    let home: LiveHome
    let actions: IOSLiveActions
    let openPage: (LiveTVScope) -> Void
    let openSport: () -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if let featured = home.featured {
                    IOSFeaturedCard(featured: featured, actions: actions).padding(.horizontal, IOSShelfGeometry.leading)
                } else {
                    IOSNoFavoritesView { openPage(.allChannels) }
                }
                ForEach(home.rows, content: row)
            }
            .padding(.bottom, 24)
        }
    }

    @ViewBuilder
    private func row(_ row: LiveHome.Row) -> some View {
        switch row.kind {
        case .channels(let scope):
            VStack(alignment: .leading, spacing: 4) {
                // The favorites are all here already.
                IOSLiveRowHeader(title: row.title, showAll: scope == .mine ? nil : { openPage(scope) })
                    .padding(.horizontal, IOSShelfGeometry.leading)
                IOSChannelRingRow(items: row.items, actions: actions)
            }
        case .sport: cards(row, showAll: openSport)
        case .tonight: cards(row, showAll: nil)
        }
    }

    private func cards(_ row: LiveHome.Row, showAll: (() -> Void)?) -> some View {
        TimelineView(.everyMinute) { context in
            IOSShelfRow(kind: .landscape, items: row.items) {
                IOSLiveRowHeader(title: row.title, showAll: showAll)
            } tile: { item, width in
                IOSLiveCardButton(item: item, now: context.date, width: width, actions: actions)
            }
        }
    }
}

/// A way to start for who has no favorite yet.
struct IOSNoFavoritesView: View {
    let browse: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("No Favorites Yet", systemImage: "star")
        } description: {
            Text("Touch and hold a channel to add it to your favorites or to a list. Tap the star beside a folder to show it here.")
        } actions: {
            Button("Browse All Channels", action: browse)
                .buttonStyle(.appProminent)
        }
    }
}
