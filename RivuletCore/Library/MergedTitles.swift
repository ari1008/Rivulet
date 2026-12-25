// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The titles of several libraries as one sorted list, read a little at a time: only the next titles of each library are
/// ever asked for. A title several libraries hold shows once, from the first of them.
actor MergedTitles {
    typealias Load = @Sendable (Page) async throws -> PagedResult<MediaItem>

    /// The orders titles of different servers can be compared in.
    static let sorts: [LibrarySortOption] = [.addedAtDesc, .titleAsc, .releaseDateDesc]

    private struct Source {
        let load: Load
        var waiting: ArraySlice<MediaItem> = []
        var offset = 0
        var isFinished = false
    }

    private let sort: LibrarySortOption
    private let pageSize: Int
    private var sources: [Source]
    private var seen = Set<String>()
    /// What each library that stopped answering said. The others go on without it.
    private(set) var failures: [any Error] = []

    init(_ sources: [Load], sort: LibrarySortOption, pageSize: Int = 60) {
        self.sources = sources.map { Source(load: $0) }
        self.sort = sort
        self.pageSize = pageSize
    }

    /// The next `count` titles, fewer at the end of the list. Throws once no library answers at all.
    func next(_ count: Int) async throws -> [MediaItem] {
        var titles: [MediaItem] = []
        while titles.count < count {
            try await refill()
            guard let index = nextSource(), let title = sources[index].waiting.popFirst() else { break }
            if isNew(title) { titles.append(title) }
        }
        if titles.isEmpty, seen.isEmpty, failures.count == sources.count, let failure = failures.first { throw failure }
        return titles
    }

    /// Asks every library with no title left waiting for its next page, all at once.
    private func refill() async throws {
        let empty = sources.indices.filter { sources[$0].waiting.isEmpty && !sources[$0].isFinished }
        guard !empty.isEmpty else { return }
        let answers = await withTaskGroup(of: (Int, Result<PagedResult<MediaItem>, any Error>).self) { group in
            for index in empty {
                let load = sources[index].load
                let page = Page(offset: sources[index].offset, limit: pageSize)
                group.addTask {
                    do { return (index, .success(try await load(page))) } catch { return (index, .failure(error)) }
                }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        try Task.checkCancellation()
        for (index, answer) in answers {
            switch answer {
            case .success(let page):
                sources[index].waiting = page.items[...]
                sources[index].offset += page.items.count
                sources[index].isFinished = page.items.isEmpty || sources[index].offset >= page.total
            case .failure(let error):
                sources[index].isFinished = true
                failures.append(error)
            }
        }
    }

    private func nextSource() -> Int? {
        sources.indices.filter { !sources[$0].waiting.isEmpty }.min { a, b in
            guard let first = sources[a].waiting.first, let second = sources[b].waiting.first else { return false }
            return Self.precedes(first, second, sort: sort)
        }
    }

    private func isNew(_ title: MediaItem) -> Bool {
        let keys = Self.identity(of: title)
        defer { seen.formUnion(keys) }
        return seen.isDisjoint(with: keys)
    }

    /// The ids films and series share between servers, and the server's own.
    nonisolated static func identity(of title: MediaItem) -> [String] {
        let shared = ["tmdb", "imdb", "tvdb"].compactMap { source in title.externalIDs?[source].map { "\(title.kind)|\(source)|\($0)" } }
        return shared + ["\(title.ref.providerID)|\(title.ref.itemID)"]
    }

    nonisolated static func precedes(_ a: MediaItem, _ b: MediaItem, sort: LibrarySortOption) -> Bool {
        switch sort {
        case .titleAsc: sortTitle(a).localizedStandardCompare(sortTitle(b)) == .orderedAscending
        case .releaseDateDesc: releaseDate(a) > releaseDate(b)
        default: (a.addedAt ?? .distantPast) > (b.addedAt ?? .distantPast)
        }
    }

    /// Plex names no sorting title in its lists, so the English articles servers leave out are left out here.
    private nonisolated static func sortTitle(_ item: MediaItem) -> String {
        if let sortTitle = item.sortTitle, !sortTitle.isEmpty { return sortTitle }
        let article = ["The ", "A ", "An "].first { item.title.hasPrefix($0) }
        return String(item.title.dropFirst(article?.count ?? 0))
    }

    private nonisolated static func releaseDate(_ item: MediaItem) -> String {
        item.releaseDate ?? item.year.map(String.init) ?? ""
    }
}
