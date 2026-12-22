// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import Foundation

/// The current `ChannelCatalog`, rebuilt off the main thread when a source changes its lineup:
/// a provider can publish tens of thousands of channels.
@MainActor
final class ChannelCatalogModel: ObservableObject {
    @Published private(set) var catalog = ChannelCatalog.empty

    private var changes: AnyCancellable?
    private var build: Task<Void, Never>?

    init(store: LiveTVDataStore = .shared) {
        changes = store.$channels.combineLatest(store.$sources)
            .debounce(for: .milliseconds(100), scheduler: DispatchQueue.main)
            .sink { [weak self] channels, sources in
                self?.rebuild(channels, sources.map { (id: $0.id, name: $0.displayName) })
            }
    }

    private func rebuild(_ channels: [UnifiedChannel], _ sources: [(id: String, name: String)]) {
        build?.cancel()
        build = Task { [weak self] in
            let catalog = await Task.detached(priority: .userInitiated) {
                ChannelCatalog(channels: channels, sourceNames: sources)
            }.value
            guard !Task.isCancelled else { return }
            self?.catalog = catalog
        }
    }
}
