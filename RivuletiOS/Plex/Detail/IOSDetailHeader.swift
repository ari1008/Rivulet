// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The top of a title's page: its picture, which fades into the page, its name and one line about it.
/// The name stands at once over a plain surface; the picture fades in when it arrives, in the same space.
struct IOSDetailHeader: View {
    let item: MediaItem
    let facts: [String]
    /// Screen size including the area under the navigation bar.
    let size: CGSize
    @State private var onScreen = false
    @State private var inView = true

    private var isWide: Bool { size.width > size.height }
    /// An iPad or Mac window, both sides: the title as large as Home's.
    private var isLarge: Bool { min(size.width, size.height) > 600 }
    private var height: CGFloat { max(isWide ? min(size.width * 9 / 16, size.height * 0.6) : size.height * 0.42, 300) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            picture
                .frame(height: height)
                .overlay(alignment: .bottomLeading) { title.padding(.horizontal, IOSShelfGeometry.leading) }
            Text(verbatim: facts.joined(separator: " · "))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(AppTheme.secondaryText)
                .padding(.horizontal, IOSShelfGeometry.leading)
        }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        .onScrollVisibilityChange(threshold: 0.3) { inView = $0 }
    }

    private var picture: some View {
        IOSItemArtwork(item: item, kind: .backdrop, width: max(size.width, height * 16 / 9), aspectRatio: 16 / 9)
            .frame(width: size.width, height: height)
            .overlay {
                IOSThemeVideoBackdrop(item: item.ref, isActive: onScreen && inView, playsThemeMusic: true).allowsHitTesting(false)
            }
            .clipped()
            .overlay {
                LinearGradient(colors: [.clear, AppTheme.background], startPoint: UnitPoint(x: 0.5, y: 0.45), endPoint: .bottom)
            }
            // The fade is extended with the art, so the strip under a side bar darkens with it.
            .backgroundExtensionEffect()
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 6) {
            IOSPlexResolvedLogo(item: item, fallbackTitle: item.showTitle, maxWidth: min(isLarge ? 460 : 360, size.width * 0.75),
                                maxHeight: isLarge ? 130 : isWide ? 110 : 90,
                                fallbackFont: isLarge ? .system(size: 60, weight: .bold) : .largeTitle.bold(), alignment: .bottomLeading, textAlignment: .leading)
            if item.kind == .episode {
                Text([item.episodeCode, item.displayTitle].compactMap(\.self).joined(separator: " · ")).font(.headline)
            }
        }
    }
}
