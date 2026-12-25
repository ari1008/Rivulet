// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import Foundation

/// The page of channels on screen. Its sections are laid out off the main thread, as one can hold a whole lineup.
@MainActor
final class LiveTVPageModel: ObservableObject {
    nonisolated struct Page: Sendable {
        let scope: LiveTVScope
        let sections: [ChannelSection]
        /// Every channel of the sections, in order: what the guide lists and a swipe in the player goes through.
        let channels: [UnifiedChannel]
        /// Each section's title, by the place of its first channel in `channels`.
        let headings: [Int: String]

        init(scope: LiveTVScope, sections: [ChannelSection]) {
            self.scope = scope
            self.sections = sections
            channels = LiveTVPage.channels(of: sections)
            headings = LiveTVPage.headings(of: sections)
        }

        @concurrent static func build(_ scope: LiveTVScope, catalog: ChannelCatalog, lineup: CountryLineup?, favoriteIds: [String],
                                      unfavoritedIds: Set<String>, lists: [ChannelList], pins: [PinnedCollection]) async -> Page {
            let favorites = scope == .mine
                ? LiveTVDataStore.favorites(in: catalog.channels, order: favoriteIds, unfavorited: unfavoritedIds) : []
            let sections = LiveTVPage.sections(for: scope, catalog: catalog, favorites: favorites, lists: lists, pins: pins, lineup: lineup)
            return Page(scope: scope, sections: sections)
        }
    }

    @Published var scope = LiveTVScope.mine
    /// Nil until the first one is laid out. It may still be the page before the one asked for.
    @Published private(set) var page: Page?
    @Published private(set) var catalog = ChannelCatalog.empty
    /// Nil until the channels' names have been read.
    @Published private(set) var lineup: CountryLineup?

    private let store: LiveTVDataStore
    private let lists: ChannelListStore
    private let catalogs: ChannelCatalogModel
    private let countries: CountryLineupModel
    private var changes: AnyCancellable?
    private var build: Task<Void, Never>?

    init(store: LiveTVDataStore = .shared, lists: ChannelListStore = .shared) {
        self.store = store
        self.lists = lists
        catalogs = ChannelCatalogModel(store: store)
        countries = CountryLineupModel(store: store)
        catalogs.$catalog.assign(to: &$catalog)
        countries.$lineup.assign(to: &$lineup)
        // Each of these fires before its new value is in place: the wait lets it land, and joins changes made together.
        changes = Publishers.MergeMany(
            $scope.map { _ in }.eraseToAnyPublisher(), $catalog.map { _ in }.eraseToAnyPublisher(),
            $lineup.map { _ in }.eraseToAnyPublisher(), store.$favoriteIds.map { _ in }.eraseToAnyPublisher(),
            store.$unfavoritedIds.map { _ in }.eraseToAnyPublisher(), lists.objectWillChange.eraseToAnyPublisher()
        )
        .debounce(for: .milliseconds(20), scheduler: DispatchQueue.main)
        .sink { [weak self] in self?.rebuild() }
    }

    /// Reads the countries of the lineup, for the pages that list them.
    func readCountries() { countries.start() }

    /// The page asked for, once it is ready.
    var current: Page? { page?.scope == scope ? page : nil }

    /// The catalog follows the lineup a moment later, as when a locked folder opens.
    var isCatchingUp: Bool {
        if case .country = scope, lineup == nil { return true }
        return current == nil || catalog.channels.count != store.channels.count
    }

    private func rebuild() {
        build?.cancel()
        build = Task { [weak self, scope, catalog, lineup, store, lists] in
            let page = await Page.build(scope, catalog: catalog, lineup: lineup, favoriteIds: store.favoriteIds,
                                        unfavoritedIds: store.unfavoritedIds, lists: lists.lists, pins: lists.pins)
            guard !Task.isCancelled else { return }
            self?.page = page
        }
    }
}
