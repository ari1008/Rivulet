// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// Every channel, favourites first, with what is on now. Picking one switches in place.
struct IOSLiveChannelPicker: View {
    /// The channels on screen now, by id.
    let playing: Set<String>
    /// Lists the matches on now first.
    var sports: SportsHub?
    let onPick: (UnifiedChannel) -> Void
    @ObservedObject private var store = LiveTVDataStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                if let sports {
                    IOSLiveMatchesSection(hub: sports, query: query) { onPick($0); dismiss() }
                }
                let favorites = filtered(store.favorites(in: store.channels))
                if !favorites.isEmpty {
                    Section("Favorites") { ForEach(favorites) { row($0) } }
                }
                Section(favorites.isEmpty && sports == nil ? "" : "All Channels") {
                    ForEach(filtered(store.channels)) { row($0) }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Channels")
            .navigationTitle("Channels")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .overlay {
                if !query.isEmpty, filtered(store.channels).isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func filtered(_ channels: [UnifiedChannel]) -> [UnifiedChannel] {
        guard !query.isEmpty else { return channels }
        return channels.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.channelNumber.map { String($0).hasPrefix(query) } == true
                || store.getCurrentProgram(for: $0)?.title.localizedCaseInsensitiveContains(query) == true
        }
    }

    private func row(_ channel: UnifiedChannel) -> some View {
        Button {
            onPick(channel)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                IOSLiveLogo(url: channel.logoURL)
                    .frame(width: 52, height: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(channel.numberAndName).foregroundStyle(Color.primary)
                    if let programme = store.getCurrentProgram(for: channel) {
                        Text(programme.displayTitle)
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if playing.contains(channel.id) {
                    Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityHidden(true)
                }
            }
        }
        .accessibilityAddTraits(playing.contains(channel.id) ? .isSelected : [])
    }
}
