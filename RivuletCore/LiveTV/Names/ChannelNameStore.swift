// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import Foundation

/// The names the household gave to channels, in place of the provider's. Shown on every page; what finds a
/// channel's guide, country and other copies still reads the provider's name (`UnifiedChannel.providerName`).
@MainActor
final class ChannelNameStore: ObservableObject {
    static let shared = ChannelNameStore()
    nonisolated static let storageKey = "liveTVChannelTitles"

    nonisolated struct Saved: SyncMergeable, Equatable {
        /// By channel id.
        var names: [String: String] = [:]

        func joined(with other: Self) -> Self { Saved(names: names.merging(other.names) { mine, _ in mine }) }

        func keeping(_ isIncluded: (String) -> Bool) -> Self { Saved(names: names.filter { isIncluded($0.key) }) }

        func applied(to channels: [UnifiedChannel]) -> [UnifiedChannel] {
            guard !names.isEmpty else { return channels }
            return channels.map { channel in names[channel.id].map(channel.renamed) ?? channel }
        }
    }

    @Published private(set) var saved: Saved

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        saved = Self.load(defaults)
    }

    /// A blank name, or the provider's own, gives the channel its first name back.
    func rename(_ channel: UnifiedChannel, to name: String) {
        let name = LiveGroupOrder.trimmed(name)
        saved.names[channel.id] = name == channel.providerName ? nil : name
        defaults.set(SyncMerge.encode(saved), forKey: Self.storageKey)
    }

    /// iCloud changed the names under us.
    func reload() { saved = Self.load(defaults) }

    private static func load(_ defaults: UserDefaults) -> Saved {
        SyncMerge.decode(Saved.self, defaults.data(forKey: storageKey)) ?? Saved()
    }
}
