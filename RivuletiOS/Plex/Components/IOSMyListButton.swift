// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Puts a title on the viewer's list or takes it off: the Plex watchlist where there is one, else the server's favorites.
/// A title neither takes shows its page instead.
struct IOSMyListButton: View {
    let item: MediaItem
    /// The copy to open, when it is not `item` itself.
    var target: MediaItem?
    var fillsWidth = false
    @EnvironmentObject private var browse: BrowseStore
    @Environment(\.plexActions) private var actions
    /// Redraws when the list changes.
    @ObservedObject private var watchlist = PlexWatchlistService.shared

    var body: some View {
        if browse.supportsWatchlist(item) {
            toggle("My List", isOn: browse.isOnWatchlist(item), icons: ("plus", "checkmark")) { actions.setWatchlisted(item, $0) }
        } else if FavoritesFeed.canFavorite(item) {
            toggle("Favorite", isOn: browse.isFavorite(item), icons: ("heart", "heart.fill")) { actions.setFavorite(item, $0) }
        } else {
            NavigationLink(value: IOSPlexDetailRoute(item: target ?? item, scope: "hero", source: item)) {
                Label("Details", systemImage: "info.circle").frame(maxWidth: fillsWidth ? .infinity : nil)
            }
            .buttonStyle(.appRaised)
        }
    }

    private func toggle(_ title: LocalizedStringKey, isOn: Bool, icons: (off: String, on: String), set: @escaping (Bool) -> Void) -> some View {
        Button { set(!isOn) } label: {
            Label(title, systemImage: isOn ? icons.on : icons.off).frame(maxWidth: fillsWidth ? .infinity : nil)
        }
        .buttonStyle(.appRaised)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
