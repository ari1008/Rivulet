// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The bar above the tab bar while a TV plays and the player is closed: a tap brings the remote control back.
struct IOSPlaybackMiniBar: View {
    @ObservedObject var controller: IOSPlaybackController

    var body: some View {
        if controller.cast.isActive {
            Cast(controller: controller, cast: controller.cast)
        } else if let session = controller.session {
            AirPlay(controller: controller, session: session, player: session.player)
        }
    }

    private struct AirPlay: View {
        let controller: IOSPlaybackController
        let session: any IOSPlaybackSession
        @ObservedObject var player: AetherPlayer

        var body: some View {
            let name: String? = if case .receiver(let name) = player.screen { name } else { nil }
            Bar(controller: controller, title: session.nowPlayingItem.title, receiver: name,
                isPlaying: player.state == .playing) { IOSWatchTogether.togglePlayPause(session) }
        }
    }

    private struct Cast: View {
        let controller: IOSPlaybackController
        @ObservedObject var cast: IOSCastController

        var body: some View {
            Bar(controller: controller, title: cast.source?.nowPlayingItem.title ?? "", receiver: cast.device?.name,
                isPlaying: cast.isPlaying, playPause: cast.playPause)
        }
    }

    private struct Bar: View {
        let controller: IOSPlaybackController
        let title: String
        let receiver: String?
        let isPlaying: Bool
        let playPause: () -> Void

        var body: some View {
            HStack(spacing: 2) {
                Button(action: controller.reopen) {
                    HStack(spacing: 12) {
                        Image(systemName: "tv").font(.title3).frame(width: 36, height: 36)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(title).font(.subheadline.weight(.semibold))
                            if let receiver {
                                Text(receiver).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityHint("Opens the remote control")
                button(isPlaying ? "Pause" : "Play", systemImage: isPlaying ? "pause.fill" : "play.fill", action: playPause)
                button("Stop", systemImage: "xmark", action: controller.close)
            }
            .buttonStyle(.plain)
            .padding(.leading, 12)
            .padding(.trailing, 6)
        }

        private func button(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                Image(systemName: systemImage).font(.title3).frame(width: 44, height: 44)
            }
            .accessibilityLabel(title)
        }
    }
}
