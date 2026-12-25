// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import Foundation

/// A grid of several libraries' titles: the first ones, then more as the viewer scrolls.
@MainActor
final class MergedTitlesModel: ObservableObject {
    @Published private(set) var titles: [MediaItem] = []
    @Published private(set) var isLoading = false
    /// Why there is nothing to show.
    @Published private(set) var failure: String?

    private static let step = 60
    private var source: MergedTitles?
    private var isAtEnd = false

    /// Starts over with these libraries. `keepingPlace` reads as many titles as are shown before replacing them, so a
    /// watched mark repaints in place.
    func load(_ libraries: [MediaLibrary], sort: LibrarySortOption, keepingPlace: Bool,
              provider: (String) -> (any MediaProvider)?) async {
        let loads = libraries.compactMap { library -> MergedTitles.Load? in
            guard let provider = provider(library.providerID) else { return nil }
            return { page in try await provider.items(in: library, sort: sort.seamSort, page: page) }
        }
        let source = MergedTitles(loads, sort: sort)
        self.source = source
        let count = keepingPlace ? max(titles.count, Self.step) : Self.step
        if !keepingPlace { titles = [] }
        failure = nil
        await read(count, from: source, replacing: true)
    }

    func loadMore() async {
        guard !isLoading, !isAtEnd, let source else { return }
        await read(Self.step, from: source, replacing: false)
    }

    private func read(_ count: Int, from source: MergedTitles, replacing: Bool) async {
        isLoading = true
        do {
            let more = try await source.next(count)
            guard source === self.source else { return }
            titles = replacing ? more : titles + more
            isAtEnd = more.count < count
        } catch {
            guard source === self.source else { return }
            if !isCancellationError(error) { failure = error.localizedDescription }
        }
        isLoading = false
    }
}
