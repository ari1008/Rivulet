// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI
import WidgetKit

/// Copies Home's titles and posters to the widgets each time Home changes.
struct IOSWidgetFeed: ViewModifier {
    @EnvironmentObject private var browse: BrowseStore
    private let store = WidgetStore()

    /// What the widgets would show; a new value starts a new copy.
    private struct Source: Equatable {
        let continueWatching: [MediaItem]
        let shelves: [MediaHub]
        let hasServers: Bool
        let refreshes: Int
    }

    private var source: Source {
        Source(continueWatching: browse.continueWatching, shelves: browse.shelves, hasServers: browse.hasServers,
               refreshes: browse.heroRefreshes)
    }

    func body(content: Content) -> some View {
        content.task(id: source) {
            // Home fills row by row at launch: wait for it to settle.
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let store else { return }
            // Empty rows with a server signed in are a launch or an outage, not an empty library.
            guard browse.hasHomeContent || !browse.hasServers else { return }
            await copy(to: store)
        }
    }

    private func copy(to store: WidgetStore) async {
        let watchlist = await browse.watchlistHeroItems()
        let toWatch = WidgetTitles.toWatch(continueWatching: browse.continueWatching, watchlist: watchlist)
        let arrivals = WidgetTitles.arrivals(browse.shelves)
        var missing = Set<String>()
        for pick in toWatch + arrivals {
            guard let name = pick.title.poster, let url = pick.posterURL, !store.hasPoster(name) else { continue }
            guard let image = await IOSArtworkCache.shared.image(for: url), let data = await Self.jpeg(image) else {
                missing.insert(name)
                continue
            }
            guard !Task.isCancelled else { return }
            try? store.writePoster(data, name: name)
        }
        let snapshot = WidgetSnapshot(toWatch: toWatch.map { Self.title($0, without: missing) },
                                      arrivals: arrivals.map { Self.title($0, without: missing) })
        guard !Task.isCancelled, snapshot != store.read() else { return }
        do {
            try store.write(snapshot)
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            // The next change of Home writes again.
        }
    }

    private static func title(_ pick: WidgetTitles.Pick, without missing: Set<String>) -> WidgetSnapshot.Title {
        var title = pick.title
        if let name = title.poster, missing.contains(name) { title.poster = nil }
        return title
    }

    /// Small: a widget is refused when its images take too much memory.
    private static func jpeg(_ image: UIImage) async -> Data? {
        let height: CGFloat = 450
        let size = CGSize(width: image.size.width * height / max(image.size.height, 1), height: height)
        return await image.byPreparingThumbnail(ofSize: size)?.jpegData(compressionQuality: 0.8)
    }
}
