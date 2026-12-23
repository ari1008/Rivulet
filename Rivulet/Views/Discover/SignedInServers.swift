// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

/// Where tvOS looks for the copy of a title: what `BrowseStore` gives iOS and Mac.
@MainActor
enum SignedInServers {
    /// The selected Plex server, then the others.
    static var providers: [any MediaProvider] {
        let registry = MediaProviderRegistry.shared
        return [registry.plexProvider].compactMap { $0 }
            + ServerDataStore.shared.sources.compactMap { registry.provider(for: $0.providerID) }
    }

    /// Whether the title's library is shown in the sidebar.
    static func isShown(_ item: MediaItem) -> Bool {
        guard let library = item.libraryID else { return true }
        // The selected server's libraries are keyed by section alone (`LibrarySettingsManager`).
        let key = item.ref.isPlex ? library : "\(item.ref.providerID)/\(library)"
        return !LibrarySettingsManager.shared.hiddenLibraryKeys.contains(key)
    }
}
