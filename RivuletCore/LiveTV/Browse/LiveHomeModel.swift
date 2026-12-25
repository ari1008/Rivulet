// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import Foundation

/// The current `LiveHome`, built again off the main thread when a channel, the guide or a choice of the viewer changes,
/// and when something shown ends.
@MainActor
final class LiveHomeModel: ObservableObject {
    /// Nil until it is first built.
    @Published private(set) var home: LiveHome?

    private let store: LiveTVDataStore
    private let lists: ChannelListStore
    private let follows: SportFollowStore
    private let matches = TonightMatches()

    init(store: LiveTVDataStore = .shared, lists: ChannelListStore = .shared, follows: SportFollowStore = .shared) {
        self.store = store
        self.lists = lists
        self.follows = follows
    }

    /// Keeps the page up to date until the task is cancelled.
    func follow(_ page: LiveTVPageModel) async {
        let (changes, feed) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        // A change made during a build asks for one more, however many there were.
        let watch = Publishers.MergeMany(
            page.$catalog.map { _ in }.eraseToAnyPublisher(), store.$epg.map { _ in }.eraseToAnyPublisher(),
            store.$favoriteIds.map { _ in }.eraseToAnyPublisher(), store.$unfavoritedIds.map { _ in }.eraseToAnyPublisher(),
            store.$recentChannelIds.map { _ in }.eraseToAnyPublisher(), store.$scheduledRecordings.map { _ in }.eraseToAnyPublisher(),
            lists.objectWillChange.eraseToAnyPublisher(), FolderLockStore.shared.objectWillChange.eraseToAnyPublisher(),
            AdultLock.shared.objectWillChange.eraseToAnyPublisher(), matches.objectWillChange.eraseToAnyPublisher()
        )
        .debounce(for: .milliseconds(100), scheduler: DispatchQueue.main)
        .sink { feed.yield() }
        defer { watch.cancel() }

        var expiry: Task<Void, Never>?
        defer { expiry?.cancel() }
        for await _ in changes {
            // An empty catalog is one not read yet: what shows stays.
            guard !page.catalog.channels.isEmpty else { continue }
            let home = await LiveHome.buildInBackground(input(page.catalog), now: Date())
            guard !Task.isCancelled else { return }
            if home != self.home { self.home = home }
            expiry?.cancel()
            expiry = Task {
                try? await Task.sleep(for: .seconds(max(1, home.expires.timeIntervalSinceNow)))
                if !Task.isCancelled { feed.yield() }
            }
        }
    }

    /// Looks for the matches of what the viewer follows until the task is cancelled. Asks nobody when they follow nothing.
    func followMatches() async {
        while !Task.isCancelled {
            if !follows.teams.isEmpty || !follows.competitions.isEmpty { await matches.load(follows) }
            let isPlaying = matches.events?.contains { $0.state == .live } ?? false
            try? await Task.sleep(for: .seconds(isPlaying ? 60 : 300))
        }
    }

    /// Call when the guide has changed: a match may have found its channel.
    func findMatchChannels() async { await matches.findChannels() }

    private func input(_ catalog: ChannelCatalog) -> LiveHome.Input {
        LiveHome.Input(catalog: catalog, epg: store.epg, favoriteIds: store.favoriteIds, unfavoritedIds: store.unfavoritedIds,
                       recentChannelIds: store.recentChannelIds, lists: lists.lists, pins: lists.pins, match: matches.onNow(),
                       lockedFolders: FolderLockStore.shared.folders, adults: AdultLock.shared.whenShut,
                       recordings: store.scheduledRecordings)
    }
}
