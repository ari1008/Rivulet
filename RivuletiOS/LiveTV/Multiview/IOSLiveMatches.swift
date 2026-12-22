// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// The matches on now that a channel shows, for a channel list. Teams only, never the score.
struct IOSLiveMatchesSection: View {
    @ObservedObject var hub: SportsHub
    let query: String
    let onPick: (UnifiedChannel) -> Void
    @State private var isLoading = true
    @ObservedObject private var follows = SportFollowStore.shared

    private var matches: [(event: SportEvent, channel: UnifiedChannel)] {
        hub.sections(sport: nil, follows: follows).flatMap(\.events)
            .filter { $0.state == .live && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) }
            .compactMap { event in hub.broadcasts[event.id]?.worthWatching(at: Date()).first.map { (event, $0.channel) } }
    }

    var body: some View {
        let matches = matches
        Section("Live Matches") {
            // One row stays when there is none, so the channels below never move under a finger.
            if matches.isEmpty {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 28)
                } else {
                    Text("No live match on your channels.").foregroundStyle(.secondary).frame(minHeight: 28)
                }
            }
            ForEach(matches, id: \.event.id, content: row)
        }
        .task {
            if hub.events.isEmpty { await hub.show(Date()) } else { await hub.refreshLive() }
            if !Task.isCancelled { isLoading = false }
        }
    }

    private func row(_ match: (event: SportEvent, channel: UnifiedChannel)) -> some View {
        Button { onPick(match.channel) } label: {
            HStack(spacing: 12) {
                Image(systemName: match.event.competition?.sport.systemImage ?? "sportscourt")
                    .frame(width: 52)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(match.event.name).foregroundStyle(Color.primary)
                    Text([match.event.competition?.name, match.channel.name].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
                .lineLimit(1)
            }
        }
    }
}
