// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The channel on screen and what it shows, on top of the player. A tap tells more about the programme.
struct IOSLivePlayerHeading: View {
    let station: Station
    let programme: UnifiedProgram?
    let openInfo: () -> Void

    var body: some View {
        Button(action: openInfo) {
            HStack(spacing: 12) {
                IOSChannelRing(station: station, progress: programme?.progress(at: Date()), size: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: programme?.displayTitle ?? station.listName).font(.headline)
                    if programme != nil {
                        Text(verbatim: station.listName).font(.subheadline).foregroundStyle(.white.opacity(0.75))
                    }
                }
                .lineLimit(1)
                .shadow(color: .black.opacity(0.5), radius: 3)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // Not disabled, which would dim the name.
        .allowsHitTesting(programme != nil)
        .accessibilityElement(children: .combine)
        .accessibilityHint(programme == nil ? "" : "Shows the programme's details")
    }
}
