// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import Foundation

/// The cards of Home's channel row, read away from the main thread: a subscription lists tens of thousands of channels.
@MainActor
final class FavoriteChannelCards: ObservableObject {
    @Published private(set) var cards: [LiveCardItem] = []
    private let store: LiveTVDataStore

    init(store: LiveTVDataStore = .shared) { self.store = store }

    /// Keeps the cards up to date until the task is cancelled.
    func follow() async {
        let (changes, feed) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let watch = Publishers.MergeMany(
            store.$channels.map { _ in }.eraseToAnyPublisher(), store.$epg.map { _ in }.eraseToAnyPublisher(),
            store.$favoriteIds.map { _ in }.eraseToAnyPublisher(), store.$unfavoritedIds.map { _ in }.eraseToAnyPublisher(),
            FolderLockStore.shared.objectWillChange.eraseToAnyPublisher(), AdultLock.shared.objectWillChange.eraseToAnyPublisher(),
            // A programme that ended gives way to the next.
            Timer.publish(every: 60, on: .main, in: .common).autoconnect().map { _ in }.eraseToAnyPublisher()
        )
        .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
        .sink { feed.yield() }
        defer { watch.cancel() }
        for await _ in changes {
            let input = LiveShelves.Input(channels: store.channels, epg: store.epg, favoriteIds: store.favoriteIds,
                                          unfavoritedIds: store.unfavoritedIds, eventSlotIds: store.eventSlotIds)
            let cards = await Self.build(input, now: Date())
            guard !Task.isCancelled else { return }
            if cards != self.cards { self.cards = cards }
        }
    }

    @concurrent nonisolated static func build(_ input: LiveShelves.Input, now: Date) async -> [LiveCardItem] {
        var input = input
        // The rows are built from the favorites alone, not the whole lineup.
        input.channels = LiveTVDataStore.favorites(in: input.channels, order: input.favoriteIds, unfavorited: input.unfavoritedIds)
        return LiveShelves.build(input, sourceIdFilter: nil, now: now, favoritesOnly: true).first { $0.id == "favorites" }?.items ?? []
    }
}
