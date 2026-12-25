// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// "Episodes" with the season menu, then the season's episodes: a list on an iPhone, a row of cards on an iPad.
struct IOSDetailEpisodes: View {
    enum Content {
        case loading, failed
        /// What the server listed; empty, `lacksFiles` says why.
        case listed([MediaItem], lacksFiles: Bool)
    }

    let show: MediaItem
    let seasons: [MediaItem]
    @Binding var seasonKey: MediaItemRef?
    let content: Content
    /// Highlighted only when there is something left to watch in this season.
    let nextUpID: MediaItemRef?
    let retry: () -> Void
    @EnvironmentObject private var browse: BrowseStore
    @Environment(\.plexActions) private var actions
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var season: MediaItem? { seasons.first { $0.ref == seasonKey } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Episodes").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                seasonMenu
            }
            .padding(.horizontal, IOSShelfGeometry.leading)
            switch content {
            case .loading: ProgressView().frame(maxWidth: .infinity).padding()
            case .failed: Button("Try Again", action: retry).padding(.horizontal, IOSShelfGeometry.leading)
            case .listed(let episodes, let lacksFiles):
                if episodes.isEmpty {
                    Text(lacksFiles ? "Your server lists this season’s episodes but has no files for them."
                         : "Your server sent no episodes for this season.")
                        .foregroundStyle(AppTheme.secondaryText)
                        .padding(.horizontal, IOSShelfGeometry.leading)
                } else {
                    list(episodes)
                }
            }
        }
    }

    @ViewBuilder
    private func list(_ episodes: [MediaItem]) -> some View {
        if sizeClass == .regular {
            IOSShelfRow(kind: .landscape, items: episodes, initialID: nextUpID) {
                EmptyView()
            } tile: { episode, width in
                IOSPlexEpisodeCell(episode: episode, isNextUp: episode.id == nextUpID, layout: .card(width))
            }
        } else {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(episodes) { episode in
                    IOSPlexEpisodeCell(episode: episode, isNextUp: episode.id == nextUpID, layout: .row)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, IOSShelfGeometry.leading)
        }
    }

    /// Switches seasons, or downloads the one showing.
    @ViewBuilder
    private var seasonMenu: some View {
        if let season {
            let canDownload = browse.canDownload(show)
            if seasons.count > 1 || canDownload {
                Menu {
                    if seasons.count > 1 {
                        Picker("Season", selection: $seasonKey) {
                            ForEach(seasons) { Text($0.seasonLabel).tag(Optional($0.ref)) }
                        }
                    }
                    if canDownload {
                        Section {
                            Button("Download Season", systemImage: "arrow.down.circle") { actions.download(season) }
                            if show.kind == .show { IOSShowDownloadMenu(show: show) }
                        }
                    }
                } label: {
                    IOSChipLabel(title: season.seasonLabel, icon: "chevron.down")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Season, \(season.seasonLabel)")
            } else {
                Text(season.seasonLabel).foregroundStyle(AppTheme.secondaryText)
            }
        }
    }
}
