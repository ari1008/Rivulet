// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// The countries whose guide is worth reading besides the everyday ones: those of the channels the viewer
/// looked at lately. A lineup can hold every country's, and their guides together are too much for a phone.
@MainActor
final class FreeGuideCountries {
    /// Past this many, the country looked at longest ago gives up its place.
    nonisolated static let limit = 8
    private nonisolated static let key = "liveTVFreeGuideCountries"
    /// More rows than any screen shows at once.
    private static let screenful = 40

    private let defaults: UserDefaults
    private let settles: Duration
    /// Told which countries were just added.
    private let onAdd: ([String]) -> Void
    /// The last channels to appear. Scrolling through a long list leaves only those it stops on.
    private var onScreen: [UnifiedChannel] = []
    private var settling: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, settles: Duration = .seconds(1), onAdd: @escaping ([String]) -> Void) {
        self.defaults = defaults
        self.settles = settles
        self.onAdd = onAdd
    }

    /// Latest first.
    nonisolated static func saved(in defaults: UserDefaults = .standard) -> [String] {
        defaults.stringArray(forKey: key) ?? []
    }

    func appeared(_ channel: UnifiedChannel) {
        guard !channel.sourceType.followsServer else { return }
        onScreen = onScreen.suffix(Self.screenful - 1) + [channel]
        settling?.cancel()
        settling = Task { [weak self, settles] in
            try? await Task.sleep(for: settles)
            guard !Task.isCancelled else { return }
            self?.settle()
        }
    }

    private func settle() {
        let seen = Set(onScreen.compactMap(ChannelName.country(of:)))
        onScreen = []
        let served = seen.filter { !FreeGuides.world(of: [$0]).isEmpty }.sorted()
        guard !served.isEmpty else { return }
        let before = Self.saved(in: defaults)
        let after = Array((served + before.filter { !served.contains($0) }).prefix(Self.limit))
        guard after != before else { return }
        defaults.set(after, forKey: Self.key)
        let added = after.filter { !before.contains($0) }
        if !added.isEmpty { onAdd(added) }
    }
}
