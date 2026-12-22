// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// The evening on one page: the viewer's matches, the next episode of their shows, and one movie.
struct IOSTonightView: View {
    @EnvironmentObject private var browse: BrowseStore
    @ObservedObject private var follows = SportFollowStore.shared
    @ObservedObject private var liveTV = LiveTVDataStore.shared
    @StateObject private var matches = TonightMatches()
    @State private var movies: [MediaItem] = []
    @State private var movieIndex = 0
    @Environment(\.scenePhase) private var scenePhase

    private var episodes: [MediaItem] { TonightPlan.episodes(browse.continueWatching) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                matchRow
                if !episodes.isEmpty {
                    IOSPlexRail(title: String(localized: "Your Shows"), kind: .landscape, items: episodes) {
                        IOSPlexContinueCard(item: $0, width: $1)
                    }
                }
                if !movies.isEmpty { movieSection(movies[movieIndex % movies.count]) }
            }
            .padding(.vertical, 16)
        }
        .navigationTitle("Tonight for You")
        .navigationBarTitleDisplayMode(.large)
        .refreshable { await matches.load(follows) }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await matches.load(follows)
                // Scores move only while something is on.
                let isLive = matches.events?.contains { $0.state == .live } ?? false
                try? await Task.sleep(for: .seconds(isLive ? 30 : 300))
            }
        }
        .task(id: liveTV.isLoadingEPG) { if !liveTV.isLoadingEPG { await matches.findChannels() } }
        .task(id: browse.shelves.map(\.id)) { await findMovies() }
    }

    // MARK: Matches

    @ViewBuilder
    private var matchRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            IOSPlexShelfHeader(title: String(localized: "Your Matches"), route: nil, badge: nil)
                .padding(.horizontal, IOSShelfGeometry.leading)
            if follows.teams.isEmpty, follows.competitions.isEmpty {
                NavigationLink(value: IOSSportRoute.browse) {
                    Label("Follow a team or a competition to see its matches here.", systemImage: "star")
                }
                .padding(.horizontal, IOSShelfGeometry.leading)
            } else if let events = matches.events {
                if events.isEmpty {
                    note(Text("None of your teams plays tonight."))
                } else {
                    ScrollView(.horizontal) {
                        HStack(spacing: 14) { ForEach(events) { IOSSportEventCard(event: $0, broadcasts: matches.broadcasts[$0.id] ?? []) } }
                    }
                    .contentMargins(.horizontal, IOSShelfGeometry.leading, for: .scrollContent)
                    .scrollIndicators(.hidden)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 170)
            }
        }
    }

    private func note(_ text: Text) -> some View {
        text.foregroundStyle(.secondary).padding(.horizontal, IOSShelfGeometry.leading)
    }

    // MARK: Movie

    private func movieSection(_ movie: MediaItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                IOSPlexShelfHeader(title: String(localized: "A Movie"), route: nil, badge: nil)
                Spacer()
                if movies.count > 1 {
                    Button("Another One", systemImage: "shuffle") { withAnimation { movieIndex += 1 } }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                }
            }
            NavigationLink(value: IOSPlexDetailRoute(item: movie, scope: "tonight")) {
                HStack(alignment: .top, spacing: 16) {
                    IOSPlexPosterCard(item: movie, width: 140, showsCaption: false)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: movie.displayTitle).font(.title3.bold())
                        if let facts = facts(movie) { Text(verbatim: facts).font(.subheadline).foregroundStyle(.secondary) }
                        ending(movie)
                        if let overview = movie.overview { Text(verbatim: overview).font(.subheadline).lineLimit(5).padding(.top, 4) }
                    }
                    .frame(maxWidth: 560, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .plexContextMenu(movie)
            .environment(\.plexZoomScope, "tonight")
            .id(movie.id)
        }
        .padding(.horizontal, IOSShelfGeometry.leading)
    }

    private func facts(_ movie: MediaItem) -> String? {
        let facts = [movie.year.map(String.init), movie.runtimeText, movie.genres?.prefix(2).joined(separator: ", ")].compactMap { $0 }
        return facts.isEmpty ? nil : facts.joined(separator: " · ")
    }

    /// When it would be over, and whether that leaves time for the next match.
    private func ending(_ movie: MediaItem) -> some View {
        TimelineView(.everyMinute) { context in
            if let end = TonightPlan.end(of: movie, from: context.date) {
                let time = end.formatted(date: .omitted, time: .shortened)
                if let match = TonightPlan.matchAfter(end, now: context.date, matches: matches.events ?? []) {
                    Text("Started now, it ends at \(time), before \(match.name)")
                } else {
                    Text("Started now, it ends at \(time)")
                }
            }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.tint)
    }

    private func findMovies() async {
        let watchlist = await browse.watchlistHeroItems()
        guard !Task.isCancelled else { return }
        let others = (browse.continueWatching + browse.shelves.flatMap(\.items)).filter(browse.isShownOnHome)
        movies = TonightPlan.movies(watchlist: watchlist, others: others, evening: TonightPlan.evening(of: Date()))
        movieIndex = 0
    }
}
