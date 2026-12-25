// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// What the live player offers besides its few buttons.
struct IOSLivePlayerMenu<Label: View>: View {
    let channel: UnifiedChannel
    let isMuted: Bool
    /// Nil when the station has one copy only.
    let quality: String?
    let showChannels: () -> Void
    let showQuality: () -> Void
    /// Nil when the guide says nothing.
    let showInfo: (() -> Void)?
    let openMultiview: () -> Void
    /// Nil when the device cannot.
    let pictureInPicture: (() -> Void)?
    let toggleMute: () -> Void
    @ViewBuilder let label: () -> Label
    @ObservedObject private var store = LiveTVDataStore.shared

    var body: some View {
        Menu {
            Section {
                Button("Channels", systemImage: "list.bullet", action: showChannels)
                if let quality {
                    Button(action: showQuality) {
                        Text("Quality")
                        Text(verbatim: quality)
                        Image(systemName: "sparkles.tv")
                    }
                }
                if let showInfo { Button("Info", systemImage: "info.circle", action: showInfo) }
                favorite
            }
            Section {
                if store.allowsMultiview { Button("Multiview", systemImage: "rectangle.split.2x2", action: openMultiview) }
                if let pictureInPicture { Button("Picture in Picture", systemImage: "pip.enter", action: pictureInPicture) }
                Button(isMuted ? "Unmute" : "Mute", systemImage: isMuted ? "speaker.wave.2" : "speaker.slash", action: toggleMute)
            }
        } label: {
            label()
        }
        .accessibilityLabel("More")
    }

    private var favorite: some View {
        let isFavorite = store.isFavorite(channel)
        return Button(isFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: isFavorite ? "star.fill" : "star") {
            store.toggleFavorite(channel)
        }
    }
}
