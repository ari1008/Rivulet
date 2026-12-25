// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import SwiftUI

/// The two actions a title's page is opened for: play it, and keep it on the device.
struct IOSDetailMainActions: View {
    let item: MediaItem
    let playTarget: MediaItem?
    /// The season showing, for a series.
    let season: MediaItem?
    let isLoading: Bool
    /// Loaded, and the server holds no episode: said on the button instead of a mute grey Play.
    let nothingToPlay: Bool
    @EnvironmentObject private var browse: BrowseStore
    @Environment(\.plexActions) private var actions
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let layout = sizeClass == .regular ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
        layout {
            // Play shows only where `IOSPlaybackGate` allows it.
            if IOSPlaybackGate.canPlay(item.ref) {
                playButton
                download
            } else if item.isMetadataOnly, browse.supportsWatchlist(item) {
                // A TMDB title (Discover) has nothing to play: the list is its main button, as on tvOS.
                IOSWatchlistToggle(item: item) { isOn, toggle in
                    Button(action: toggle) { Label("My List", systemImage: isOn ? "checkmark" : "plus").frame(maxWidth: .infinity) }
                        .buttonStyle(.appProminent)
                }
            }
        }
        .frame(maxWidth: 620)
    }

    @ViewBuilder
    private var download: some View {
        if browse.canDownload(item) {
            if item.isPlayable {
                IOSDownloadButton(item: item, style: .block)
            } else if let season {
                Button { actions.download(season) } label: {
                    Label("Download Season", systemImage: "arrow.down.to.line").frame(maxWidth: .infinity)
                }
                .buttonStyle(.appRaised)
            }
        }
    }

    private var playButton: some View {
        Button {
            if let playTarget { actions.play(playTarget) }
        } label: {
            HStack(spacing: 8) {
                if let playTarget, actions.preparingID == playTarget.ref.actionKey {
                    ProgressView().tint(AppTheme.onProminent)
                } else {
                    Image(systemName: nothingToPlay ? "play.slash.fill" : "play.fill")
                }
                Text(verbatim: playTitle)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.appProminent)
        .disabled(playTarget == nil)
        .opacity(playTarget == nil && isLoading ? 0.6 : 1)
    }

    private var playTitle: String {
        if nothingToPlay { return String(localized: "No Episodes Available") }
        let verb = playTarget?.isInProgress == true ? String(localized: "Resume") : String(localized: "Play")
        // A series says which episode; a movie, how much is left of it.
        let isSeries = !item.isPlayable
        guard let more = isSeries ? playTarget?.episodeCode : playTarget?.timeLeftText else { return verb }
        return isSeries ? "\(verb) \(more)" : "\(verb) · \(more)"
    }
}

/// Everything else to do with a title: one named icon each.
struct IOSDetailQuickActions: View {
    let item: MediaItem
    let detail: MediaItemDetail?
    @EnvironmentObject private var browse: BrowseStore
    @Environment(\.plexActions) private var actions
    @State private var rating: TrackedTitle?
    private let tracking = TrackingHub.shared

    private var canPlay: Bool { IOSPlaybackGate.canPlay(item.ref) }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 0) { buttons(fills: true) }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 16) { buttons(fills: false) }
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: 620)
        .buttonStyle(.plain)
        .sheet(item: $rating) { IOSRatingSheet(title: $0) }
    }

    @ViewBuilder
    private func buttons(fills: Bool) -> some View {
        if !item.isMetadataOnly {
            if browse.supportsWatchlist(item) {
                IOSWatchlistToggle(item: item) { isOn, toggle in
                    button("My List", isOn ? "checkmark" : "plus", isOn: isOn, fills: fills, action: toggle)
                }
            }
            button("Watched", item.countsAsWatched ? "checkmark.circle.fill" : "checkmark.circle", isOn: item.countsAsWatched, fills: fills) {
                actions.setWatched(item, !item.countsAsWatched)
            }
            if FavoritesFeed.canFavorite(item) {
                let isFavorite = browse.isFavorite(item)
                button("Favorite", isFavorite ? "heart.fill" : "heart", isOn: isFavorite, fills: fills) { actions.setFavorite(item, !isFavorite) }
            }
        }
        if let tracked = detail.flatMap(TrackedTitle.init)?.whole {
            let isRated = !tracking.opinion(of: tracked).isEmpty
            if isRated || !tracking.connected.isEmpty {
                button("Rate", isRated ? "star.fill" : "star", isOn: isRated, fills: fills) { rating = tracked }
            }
        }
        if canPlay, item.kind == .show {
            button("Shuffle", "shuffle", fills: fills) { actions.shuffleShow(item) }
                .disabled(actions.preparingID == IOSPlexActions.shuffleID(providerID: item.ref.providerID, itemID: item.ref.itemID))
        }
        // Its actions (refresh metadata, playlists) need the title on a server.
        if !item.isMetadataOnly {
            Menu {
                // No Delete: the page would be left showing what it deleted.
                IOSPlexItemMenu(item: item, showsPlay: false, showsWatchlist: false, showsFavorite: false, showsDelete: false)
            } label: {
                label("More", "ellipsis", fills: fills)
            }
        }
    }

    private func button(_ title: LocalizedStringKey, _ icon: String, isOn: Bool = false, fills: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { label(title, icon, fills: fills) }.accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func label(_ title: LocalizedStringKey, _ icon: String, fills: Bool) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.title3).frame(minHeight: 24)
            Text(title).font(.caption.weight(.medium)).lineLimit(1).fixedSize()
        }
        .foregroundStyle(AppTheme.text)
        .padding(.horizontal, 4)
        .frame(minWidth: 48, maxWidth: fills ? .infinity : nil, minHeight: 48)
        .contentShape(.rect)
    }
}

/// Knows whether the title is on the Plex watchlist, as its server says, and turns it over.
private struct IOSWatchlistToggle<Label: View>: View {
    let item: MediaItem
    @ViewBuilder let label: (_ isOn: Bool, _ toggle: @escaping () -> Void) -> Label
    @EnvironmentObject private var browse: BrowseStore
    @Environment(\.plexActions) private var actions
    @State private var isOn = false

    var body: some View {
        label(isOn) { actions.setWatchlisted(item, !isOn) }
            .task(id: item.ref) { await load() }
            .onReceive(PlexWatchlistService.shared.$watchlistItems.dropFirst()) { _ in Task { await load() } }
    }

    private func load() async {
        if let state = await browse.watchlistState(item) { isOn = state }
    }
}
