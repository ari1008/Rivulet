// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The films and series of one subscription, on this device. The lists run to tens of thousands of
/// titles, so they are read once, kept on disk and read again after a day; sorting and searching
/// them happens here, away from the main thread.
actor XtreamCatalog {
    static let lifetime: TimeInterval = 24 * 3600
    /// How long a title's details stand before they are asked for again.
    private static let detailLifetime: TimeInterval = 600
    /// A refresh that failed waits this long before the next, so a panel that is down is left alone.
    private static let retryDelay: TimeInterval = 900

    private struct Saved: Codable {
        var films = XtreamShelf()
        var series = XtreamShelf()
        var readAt = Date.distantPast
    }

    struct Query: Hashable {
        let kind: XtreamShelf.Kind
        var sort = SortOption.addedAtDesc
        var category: String?
        var decade: Int?
    }

    private let service: XtreamService
    private let file: URL
    private var saved: Saved?
    private var readsDisk = true
    private var loading: Task<Void, Error>?
    private var lastFailure: Date?
    /// The last listing asked for: a grid asks for it page after page.
    private var listing: (query: Query, titles: [XtreamTitle])?
    /// Names as a search compares them, made at the first search.
    private var searchNames: [XtreamShelf.Kind: [String]] = [:]
    private var films: [String: (at: Date, task: Task<XtreamFilm, Error>)] = [:]
    private var series: [String: (at: Date, task: Task<XtreamSeries, Error>)] = [:]

    /// `name` tells one subscription's file from another's.
    init(service: XtreamService, name: String,
         directory: URL = .cachesDirectory.appending(path: "XtreamCatalog", directoryHint: .isDirectory)) {
        self.service = service
        file = directory.appending(path: name)
    }

    // MARK: Loading

    /// Returns once there is something to show. A list that is a day old is shown while it is read again.
    func load() async throws {
        if readsDisk {
            readsDisk = false
            if saved == nil { saved = readFile() }
        }
        guard let saved else { return try await refresh() }
        let isRecentFailure = lastFailure.map { Date().timeIntervalSince($0) < Self.retryDelay } ?? false
        if Date().timeIntervalSince(saved.readAt) > Self.lifetime, !isRecentFailure { Task { try? await refresh() } }
    }

    /// Reads both lists from the panel. One that fails keeps what it had; with neither, this throws.
    func refresh() async throws {
        if let loading { return try await loading.value }
        let task = Task { try await fetch() }
        loading = task
        defer { loading = nil }
        try await task.value
    }

    private func fetch() async throws {
        var next = saved ?? Saved()
        var failures: [Error] = []
        do { next.films = try await service.shelf(.films) } catch { failures.append(error) }
        do { next.series = try await service.shelf(.series) } catch { failures.append(error) }
        lastFailure = failures.isEmpty ? nil : Date()
        if failures.count == 2, let error = failures.first { throw error }
        // Half a catalog is shown now and asked for again next time.
        next.readAt = failures.isEmpty ? Date() : saved?.readAt ?? .distantPast
        saved = next
        listing = nil
        searchNames = [:]
        writeFile(next)
    }

    /// Not encrypted, unlike the channels: titles and pictures carry no login.
    private func readFile() -> Saved? {
        guard let packed = try? Data(contentsOf: file),
              let json = try? (packed as NSData).decompressed(using: .lz4) else { return nil }
        return try? JSONDecoder().decode(Saved.self, from: json as Data)
    }

    private func writeFile(_ saved: Saved) {
        guard let json = try? JSONEncoder().encode(saved),
              let packed = try? (json as NSData).compressed(using: .lz4) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? (packed as Data).write(to: file, options: .atomic)
    }

    // MARK: Reading

    private func shelf(_ kind: XtreamShelf.Kind) -> XtreamShelf {
        (kind == .films ? saved?.films : saved?.series) ?? XtreamShelf()
    }

    func count(_ kind: XtreamShelf.Kind) -> Int { shelf(kind).titles.count }

    /// The categories that hold something, in the panel's order.
    func categories(_ kind: XtreamShelf.Kind) -> [XtreamCategory] {
        let used = Set(shelf(kind).titles.flatMap(\.categories))
        return shelf(kind).categories.filter { used.contains($0.id) }
    }

    func decades(_ kind: XtreamShelf.Kind) -> [Int] {
        Array(Set(shelf(kind).titles.compactMap(\.year).map { $0 / 10 * 10 })).sorted(by: >)
    }

    func title(_ kind: XtreamShelf.Kind, id: String) -> XtreamTitle? { shelf(kind).titles.first { $0.id == id } }

    /// `excluded` titles are left out (the watched ones, when only the others are wanted).
    func page(_ query: Query, excluding excluded: Set<String> = [], page: Page) -> PagedResult<XtreamTitle> {
        var titles = sorted(query)
        if !excluded.isEmpty { titles.removeAll { excluded.contains($0.id) } }
        let end = page.offset + page.limit
        return PagedResult(items: Array(titles.dropFirst(page.offset).prefix(page.limit)), total: titles.count,
                           nextPage: end < titles.count ? Page(offset: end, limit: page.limit) : nil)
    }

    /// The newest titles of every category, by its id. One pass: some panels have hundreds of categories.
    func newest(_ kind: XtreamShelf.Kind, perCategory limit: Int) -> [String: [XtreamTitle]] {
        var found: [String: [XtreamTitle]] = [:]
        for title in sorted(Query(kind: kind)) {
            for category in title.categories where found[category, default: []].count < limit { found[category, default: []].append(title) }
        }
        return found
    }

    private func sorted(_ query: Query) -> [XtreamTitle] {
        if let listing, listing.query == query { return listing.titles }
        let kept = shelf(query.kind).titles.filter { title in
            (query.category.map(title.categories.contains) ?? true)
                && (query.decade.map { decade in title.year.map { $0 / 10 * 10 == decade } ?? false } ?? true)
        }
        let titles = Self.sorted(kept, by: query.sort)
        listing = (query, titles)
        return titles
    }

    /// Titles the panel says nothing about (no year, no rating) come last whichever way it goes.
    private static func sorted(_ titles: [XtreamTitle], by sort: SortOption) -> [XtreamTitle] {
        func by(_ key: (XtreamTitle) -> Double?, ascending: Bool) -> [XtreamTitle] {
            titles.sorted { a, b in
                guard let left = key(a) else { return false }
                guard let right = key(b) else { return true }
                return ascending ? left < right : left > right
            }
        }
        func byName(_ a: XtreamTitle, _ b: XtreamTitle) -> Bool {
            a.sortName.compare(b.sortName, options: [.caseInsensitive, .diacriticInsensitive, .numeric]) == .orderedAscending
        }
        return switch sort {
        case .titleAsc: titles.sorted(by: byName)
        case .titleDesc: titles.sorted { byName($1, $0) }
        case .releaseDateDesc: by({ $0.year.map(Double.init) }, ascending: false)
        case .releaseDateAsc: by({ $0.year.map(Double.init) }, ascending: true)
        case .ratingDesc: by(\.rating, ascending: false)
        case .addedAtAsc: by({ Double($0.added) }, ascending: true)
        case .addedAtDesc, .lastContentAddedDesc: by({ Double($0.added) }, ascending: false)
        }
    }

    /// Titles whose name has every word of `text`, the best match first.
    func search(_ text: String, _ kind: XtreamShelf.Kind, limit: Int) -> [XtreamTitle] {
        let words = SearchRank.normalized(text).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        let titles = shelf(kind).titles
        let names = searchNames[kind] ?? titles.map { SearchRank.normalized($0.name) }
        searchNames[kind] = names
        let found = zip(titles, names).filter { _, name in words.allSatisfy(name.contains) }.map(\.0)
        return SearchRank.matching(found, query: text, minimum: .none, limit: limit, name: \.sortName)
    }

    /// Others in the title's first category, the best rated first.
    func similar(to id: String, _ kind: XtreamShelf.Kind, limit: Int) -> [XtreamTitle] {
        guard let category = title(kind, id: id)?.categories.first else { return [] }
        let others = shelf(kind).titles.filter { $0.id != id && $0.categories.contains(category) }
        return Array(Self.sorted(others, by: .ratingDesc).prefix(limit))
    }

    func random(_ kind: XtreamShelf.Kind, excluding excluded: Set<String>, limit: Int) -> [XtreamTitle] {
        Array(shelf(kind).titles.filter { !excluded.contains($0.id) }.shuffled().prefix(limit))
    }

    // MARK: Details

    /// A page and its player ask several times within seconds: they share one request.
    func film(id: String) async throws -> XtreamFilm {
        if let known = films[id], Date().timeIntervalSince(known.at) < Self.detailLifetime { return try await known.task.value }
        let task = Task { [service] in try await service.film(id: id) }
        films[id] = (Date(), task)
        do { return try await task.value } catch {
            films[id] = nil
            throw error
        }
    }

    func series(id: String) async throws -> XtreamSeries {
        if let known = series[id], Date().timeIntervalSince(known.at) < Self.detailLifetime { return try await known.task.value }
        let task = Task { [service] in try await service.series(id: id) }
        series[id] = (Date(), task)
        do { return try await task.value } catch {
            series[id] = nil
            throw error
        }
    }
}
