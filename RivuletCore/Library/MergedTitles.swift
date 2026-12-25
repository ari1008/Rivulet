// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The titles of several libraries as one sorted list. A title several libraries hold shows once, from the first of them.
nonisolated enum MergedTitles {
    /// The orders titles of different servers can be compared in.
    static let sorts: [LibrarySortOption] = [.addedAtDesc, .titleAsc, .releaseDateDesc]

    /// What is known of one library, in the list's order.
    struct Listing: Sendable {
        /// Its first titles, as the server gives them.
        var confirmed: [MediaItem] = []
        /// The titles the device kept. Those that come after the confirmed ones follow them until the server speaks.
        var kept: [MediaItem] = []
        /// The server gave everything it has.
        var isFinished = false
        /// More titles are on their way, soon: the list stops where this library runs out, or theirs would push in above.
        var isAnswering = false

        /// Adds, after the titles kept, those of `titles` that come later.
        mutating func keep(_ titles: [MediaItem], sort: LibrarySortOption) {
            guard let last = kept.last ?? confirmed.last else { return kept = titles }
            let known = Set((confirmed + kept).map(\.ref))
            kept += titles.drop { !precedes(last, $0, sort: sort) }.filter { !known.contains($0.ref) }
        }

        fileprivate func following(_ sort: LibrarySortOption) -> ArraySlice<MediaItem> {
            guard !isFinished else { return [] }
            guard let last = confirmed.last else { return kept[...] }
            return kept.drop { !precedes(last, $0, sort: sort) }
        }
    }

    struct Page: Sendable {
        var titles: [MediaItem] = []
        /// The libraries whose server has to say more for the list to be sure this far.
        var unsure = Set<Int>()
    }

    /// The first `limit` titles of these libraries together.
    static func page(_ listings: [Listing], sort: LibrarySortOption, limit: Int) -> Page {
        var rest = listings.map { [$0.confirmed[...], $0.following(sort)] }
        var used = listings.map { _ in 0 }
        var page = Page()
        var seen = Set<String>()
        while page.titles.count < limit {
            page.unsure.formUnion(listings.indices.filter { !listings[$0].isFinished && used[$0] >= listings[$0].confirmed.count })
            for index in rest.indices where rest[index][0].isEmpty { rest[index].swapAt(0, 1) }
            if listings.indices.contains(where: { listings[$0].isAnswering && rest[$0][0].isEmpty }) { break }
            var next: (index: Int, title: MediaItem)?
            for index in rest.indices {
                guard let title = rest[index][0].first else { continue }
                if let best = next, !precedes(title, best.title, sort: sort) { continue }
                next = (index, title)
            }
            guard let next else { break }
            rest[next.index][0].removeFirst()
            used[next.index] += 1
            let keys = identity(of: next.title)
            if seen.isDisjoint(with: keys) { page.titles.append(next.title) }
            seen.formUnion(keys)
        }
        return page
    }

    /// `titles`, then those of `shown` they lack, to the same length: while libraries answer, the end of a list on screen
    /// does not come and go.
    static func filled(_ titles: [MediaItem], from shown: [MediaItem]) -> [MediaItem] {
        let known = Set(titles.flatMap(identity))
        return titles + shown.lazy.filter { known.isDisjoint(with: identity(of: $0)) }.prefix(shown.count - titles.count)
    }

    /// The ids films and series share between servers, and the server's own.
    static func identity(of title: MediaItem) -> [String] {
        let shared = ["tmdb", "imdb", "tvdb"].compactMap { source in title.externalIDs?[source].map { "\(title.kind)|\(source)|\($0)" } }
        return shared + ["\(title.ref.providerID)|\(title.ref.itemID)"]
    }

    static func precedes(_ a: MediaItem, _ b: MediaItem, sort: LibrarySortOption) -> Bool {
        switch sort {
        case .titleAsc: sortTitle(a).localizedStandardCompare(sortTitle(b)) == .orderedAscending
        case .releaseDateDesc: releaseDate(a) > releaseDate(b)
        default: (a.addedAt ?? .distantPast) > (b.addedAt ?? .distantPast)
        }
    }

    /// Plex names no sorting title in its lists, so the English articles servers leave out are left out here.
    private static func sortTitle(_ item: MediaItem) -> String {
        if let sortTitle = item.sortTitle, !sortTitle.isEmpty { return sortTitle }
        let article = ["The ", "A ", "An "].first { item.title.hasPrefix($0) }
        return String(item.title.dropFirst(article?.count ?? 0))
    }

    private static func releaseDate(_ item: MediaItem) -> String {
        item.releaseDate ?? item.year.map(String.init) ?? ""
    }
}
