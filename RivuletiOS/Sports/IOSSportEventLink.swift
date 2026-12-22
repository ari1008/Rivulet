// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// What a tap on an event does: plays its channel while it is on, opens its page otherwise.
/// Both buttons here carry a style of their own: without one, a tap anywhere on a list row sets off all its buttons.
struct IOSSportEventLink<Label: View>: View {
    let event: SportEvent
    /// Nil when there is nothing to play.
    let channel: UnifiedChannel?
    @ViewBuilder let label: () -> Label
    @EnvironmentObject private var playback: IOSPlaybackController

    var body: some View {
        if let channel {
            Button { playback.playLive(channel) } label: { label() }
                .buttonStyle(.plain)
                .accessibilityHint("Plays \(channel.name)")
        } else {
            NavigationLink(value: IOSSportRoute.event(event)) { label() }
        }
    }
}

/// Opens the page of an event whose tap plays a channel: its other channels, its recap.
struct IOSSportEventInfoButton: View {
    let event: SportEvent

    var body: some View {
        NavigationLink(value: IOSSportRoute.event(event)) {
            Image(systemName: "info.circle")
                .font(.title3)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .navigationLinkIndicatorVisibility(.hidden)
        .accessibilityLabel("Match Details and Channels")
    }
}
