// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import Foundation

/// The current `CountryLineup`, rebuilt off the main thread when a source changes its channels.
/// Nothing is read before `start`: most visits to Live TV never open the page.
@MainActor
final class CountryLineupModel: ObservableObject {
    /// Nil until the names have been read.
    @Published private(set) var lineup: CountryLineup?

    private let store: LiveTVDataStore
    private var changes: AnyCancellable?
    private var build: Task<Void, Never>?

    init(store: LiveTVDataStore = .shared) { self.store = store }

    func start() {
        guard changes == nil else { return }
        changes = store.$channels
            .debounce(for: .milliseconds(100), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.rebuild($0) }
    }

    private func rebuild(_ channels: [UnifiedChannel]) {
        build?.cancel()
        build = Task { [weak self] in
            let lineup = await Task.detached(priority: .userInitiated) { CountryLineup(channels: channels) }.value
            guard !Task.isCancelled else { return }
            self?.lineup = lineup
        }
    }
}
