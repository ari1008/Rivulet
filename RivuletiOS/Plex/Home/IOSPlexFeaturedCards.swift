// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The titles put forward on an iPhone: one card a page, with what is needed to play it. Nothing turns by itself.
struct IOSPlexFeaturedCards: View {
    let items: [MediaItem]
    /// Screen size including the area under the navigation bar.
    let size: CGSize
    @Binding var selection: MediaItemRef?
    /// A page's artwork is on screen.
    var onPageShown: ((MediaItemRef) -> Void)?
    @ScaledMetric(relativeTo: .title) private var minimumHeight: CGFloat = 320

    private var width: CGFloat { max(0, size.width - 2 * IOSShelfGeometry.leading) }
    /// A poster's shape, kept short of the screen so the next row shows under it.
    private var height: CGFloat { max(minimumHeight, min(width * 1.25, size.height * 0.56)) }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(items) { item in
                    IOSPlexFeaturedCard(item: item, size: CGSize(width: width, height: height), isShown: item.id == (selection ?? items.first?.id))
                        .environment(\.onArtworkShown, onPageShown.map { report in { report(item.id) } })
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $selection)
        .contentMargins(.horizontal, IOSShelfGeometry.leading, for: .scrollContent)
        .environment(\.plexZoomScope, "hero")
    }
}

private struct IOSPlexFeaturedCard: View {
    let item: MediaItem
    let size: CGSize
    let isShown: Bool
    @Environment(\.plexActions) private var actions
    @Environment(\.heroCopies) private var copies
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Video plays only while the card is on screen.
    @State private var inView = false

    /// What the card opens and plays: your copy of a Discover title when a server has it.
    private var target: MediaItem { copies[item.ref] ?? item }

    var body: some View {
        ZStack(alignment: .bottom) {
            NavigationLink(value: IOSPlexDetailRoute(item: target, scope: "hero", source: item)) { picture }
                .buttonStyle(.plain)
                .accessibilityLabel([item.showTitle, item.featuredLine].filter { !$0.isEmpty }.joined(separator: ", "))
            controls.padding(16)
        }
        .frame(width: size.width, height: size.height)
        // The name and buttons stand on this until the picture arrives.
        .background(AppTheme.surface)
        .clipShape(.rect(cornerRadius: 20))
        .plexZoomSource(item)
        .onScrollVisibilityChange(threshold: 0.5) { inView = $0 }
        .onDisappear { inView = false }
    }

    private var picture: some View {
        IOSItemArtwork(item: item, kind: .backdrop, width: size.height * 16 / 9, aspectRatio: 16 / 9, swapsTitledBackdrop: true)
            .frame(width: size.width, height: size.height)
            .overlay { IOSThemeVideoBackdrop(item: item.ref, isActive: isShown && inView).allowsHitTesting(false) }
            .clipped()
            .overlay {
                LinearGradient(colors: [.clear, AppTheme.background.opacity(0.95)], startPoint: UnitPoint(x: 0.5, y: 0.4), endPoint: UnitPoint(x: 0.5, y: 0.9))
            }
            .contentShape(.rect)
    }

    private var controls: some View {
        VStack(spacing: 12) {
            VStack(spacing: 8) {
                IOSPlexResolvedLogo(item: item, fallbackTitle: item.showTitle, maxWidth: size.width * 0.75, maxHeight: 90,
                                    fallbackFont: .largeTitle.bold(), alignment: .bottom, textAlignment: .center)
                Text(verbatim: item.featuredLine).font(.subheadline).foregroundStyle(AppTheme.text).lineLimit(1)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                // Play shows only where `IOSPlaybackGate` allows it.
                if IOSPlaybackGate.canPlay(target.ref) {
                    Button { actions.play(target) } label: {
                        Label(target.isInProgress ? "Resume" : "Play", systemImage: "play.fill")
                            .overlay { if actions.preparingID == target.ref.actionKey { ProgressView() } }
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.appProminent)
                }
                IOSMyListButton(item: item, target: target, fillsWidth: true)
            }
        }
    }
}

extension MediaItem {
    /// "TV Show · Mystery · 2024", under a featured title.
    var featuredLine: String {
        let type: String? = switch kind {
        case .movie: String(localized: "Movie")
        case .show: String(localized: "TV Show")
        default: episodeCode
        }
        return [type, genres?.first, year.map(String.init)].compactMap(\.self).joined(separator: " · ")
    }
}
