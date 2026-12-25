// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The films and series of one subscription, on this device. The lists run to tens of thousands of
/// titles, so they are read once, kept on disk (`XtreamTitleTable`) and read again after a day; sorting
/// and searching them happens here, away from the main thread.
actor XtreamCatalog {
    static let lifetime: TimeInterval = 24 * 3600
    /// How long a title's details stand before they are asked for again.
    private static let detailLifetime: TimeInterval = 600
    /// A refresh that failed waits this long before the next, so a panel that is down is left alone.
    private static let retryDelay: TimeInterval = 900

    /// A half of the catalog, with what the adult lock lets through: all that lists, rows and searches read.
    private struct Shelf {
        let table: XtreamTitleTable
        let folders: [String: ChannelFolder]
        let isShown: [Bool]
        let count: Int

        func titles(_ places: some Sequence<Int>) -> [XtreamTitle] { places.map(table.title) }
        func shown(in category: Int) -> [Int] { table.members[category].map(Int.init).filter { isShown[$0] } }
    }

    /// What the app shows of the lists before a page opens them: reading 250,000 titles for two numbers took a
    /// third of a launch and 200 MB.
    struct Summary: Codable {
        /// What the adult lock hid when the titles were counted: another answer needs another count.
        let shield: AdultShield
        let folders: Set<ChannelFolder>
        let adults: AdultContent.Found
        let films: Int
        let series: Int

        func counts(under shield: AdultShield) -> Bool { shield.limited(to: folders) == self.shield }
    }

    struct Query: Hashable {
        let kind: XtreamShelf.Kind
        var sort = SortOption.addedAtDesc
        var category: String?
        var decade: Int?
    }

    private let service: XtreamService
    private let files: [XtreamShelf.Kind: URL]
    /// What versions before 2026-12-25 kept.
    private let oldFile: URL
    private let summaryFile: URL
    private var tables: [XtreamShelf.Kind: XtreamTitleTable] = [:]
    /// The Live TV source these come from, as in its folders' names.
    nonisolated let sourceID: String
    private var shield = AdultShield()
    private var shelves: [XtreamShelf.Kind: Shelf] = [:]
    private var adults: AdultContent.Found?
    private var readsDisk = true
    private var loading: Task<Void, Error>?
    private var lastFailure: Date?
    /// The last listing asked for: a grid asks for it page after page.
    private var listing: (query: Query, excluded: Set<String>, places: [Int])?
    private var films: [String: (at: Date, task: Task<XtreamFilm, Error>)] = [:]
    private var series: [String: (at: Date, task: Task<XtreamSeries, Error>)] = [:]

    /// `name` tells one subscription's file from another's.
    init(service: XtreamService, name: String, sourceID: String,
         directory: URL = .cachesDirectory.appending(path: "XtreamCatalog", directoryHint: .isDirectory)) {
        self.service = service
        self.sourceID = sourceID
        files = Dictionary(uniqueKeysWithValues: XtreamShelf.Kind.allCases.map { ($0, directory.appending(path: "\(name)-\($0.rawValue)")) })
        oldFile = directory.appending(path: name)
        summaryFile = directory.appending(path: name + "-summary")
    }

    // MARK: Loading

    /// Returns once there is something to show. A list that is a day old is shown while it is read again.
    func load() async throws {
        readSaved()
        guard !tables.isEmpty else { return try await refresh() }
        let isRecentFailure = lastFailure.map { Date().timeIntervalSince($0) < Self.retryDelay } ?? false
        // Half a catalog is shown now and asked for again next time.
        let readAt = XtreamShelf.Kind.allCases.map { tables[$0]?.readAt ?? .distantPast }.min() ?? .distantPast
        if Date().timeIntervalSince(readAt) > Self.lifetime, !isRecentFailure { Task { try? await refresh() } }
    }

    /// Everything that reads the titles comes through here, so none is taken for unknown, or for allowed, before they are in.
    private func readSaved() {
        guard readsDisk else { return }
        readsDisk = false
        rewriteOldFile()
        for (kind, file) in files where tables[kind] == nil { tables[kind] = XtreamTitleTable(file: file) }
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
        readSaved()
        var read: [XtreamShelf.Kind: XtreamTitleTable] = [:], failure: Error?
        for (kind, file) in files {
            do { read[kind] = try await Self.table(of: kind, from: service, in: file) } catch { failure = error }
        }
        lastFailure = failure.map { _ in Date() }
        if read.isEmpty, let failure { throw failure }
        tables.merge(read) { _, new in new }
        adults = nil
        try? FileManager.default.removeItem(at: summaryFile)
        forgetLists()
    }

    /// Off the actor: the pages go on reading the old list while the new one is sorted and written.
    /// Not encrypted, unlike the channels: titles and pictures carry no login.
    private nonisolated static func table(of kind: XtreamShelf.Kind, from service: XtreamService, in file: URL) async throws -> XtreamTitleTable? {
        let shelf = try await service.shelf(kind)
        return try await Task.detached(priority: .utility) {
            try XtreamTitleTable.write(shelf, readAt: Date(), to: file)
            return XtreamTitleTable(file: file)
        }.value
    }

    /// Spares the first launch after an update the download of both lists. Seconds of work, so it is done before a page asks.
    func rewriteOldFile() {
        struct Saved: Decodable { let films, series: XtreamShelf, readAt: Date }
        guard let packed = try? Data(contentsOf: oldFile) else { return }
        try? FileManager.default.removeItem(at: oldFile)
        guard let json = try? (packed as NSData).decompressed(using: .lz4),
              let saved = try? JSONDecoder().decode(Saved.self, from: json as Data) else { return }
        for (kind, file) in files { try? XtreamTitleTable.write(kind == .films ? saved.films : saved.series, readAt: saved.readAt, to: file) }
    }

    // MARK: Reading

    /// Everything the subscription has, locked or not.
    private func table(_ kind: XtreamShelf.Kind) -> XtreamTitleTable? {
        readSaved()
        return tables[kind]
    }

    private func shelf(_ kind: XtreamShelf.Kind) -> Shelf? {
        if let known = shelves[kind] { return known }
        guard let table = table(kind) else { return nil }
        let folders = folders(of: table)
        var isShown = [Bool](repeating: true, count: table.count)
        if shield.isUp {
            // Nothing else can be hidden: the rest is not even read.
            var suspects = Set(table.adults)
            for (category, members) in zip(table.categories, table.members) where folders[category.id].map(shield.folders.contains) == true {
                suspects.formUnion(members)
            }
            for place in suspects.map(Int.init) {
                let title = table.title(place)
                isShown[place] = !shield.hides(title.categories.compactMap { folders[$0] }, isAdult: title.isAdult)
            }
        }
        let shelf = Shelf(table: table, folders: folders, isShown: isShown, count: isShown.count { $0 })
        shelves[kind] = shelf
        return shelf
    }

    /// A folder of the same name among films and series is one.
    private func folders(of table: XtreamTitleTable) -> [String: ChannelFolder] {
        Dictionary(table.categories.map { ($0.id, ChannelFolder(sourceId: sourceID, title: $0.name)) }, uniquingKeysWith: { first, _ in first })
    }

    /// Hides what the adult lock says.
    func show(through shield: AdultShield) {
        guard shield != self.shield else { return }
        self.shield = shield
        forgetLists()
    }

    private func forgetLists() {
        shelves = [:]
        listing = nil
    }

    /// The pornography of the whole catalog.
    func adultContent() -> AdultContent.Found {
        if let adults { return adults }
        var counts: [ChannelFolder: (all: Int, adult: Int)] = [:]
        for table in XtreamShelf.Kind.allCases.compactMap(table) {
            let marked = Set(table.adults)
            for (category, members) in zip(table.categories, table.members) where !members.isEmpty {
                let folder = ChannelFolder(sourceId: sourceID, title: category.name), known = counts[folder] ?? (0, 0)
                counts[folder] = (known.all + members.count, known.adult + members.count(where: marked.contains))
            }
        }
        let found = AdultContent.found(counts: counts)
        if !tables.isEmpty { adults = found }
        return found
    }

    /// Every folder that is not hidden, films' first.
    func visibleFolders() -> [ChannelFolder] {
        var seen = Set<ChannelFolder>()
        return XtreamShelf.Kind.allCases.flatMap { kind in categories(kind).map { ChannelFolder(sourceId: sourceID, title: $0.name) } }
            .filter { seen.insert($0).inserted }
    }

    /// The folders a title is in, and whether the panel marks it.
    func place(_ kind: XtreamShelf.Kind, id: String) -> (folders: [ChannelFolder], isAdult: Bool)? {
        guard let title = title(kind, id: id), let folders = shelf(kind)?.folders else { return nil }
        return (title.categories.compactMap { folders[$0] }, title.isAdult)
    }

    /// Whether the adult lock hides this title.
    func isHidden(_ kind: XtreamShelf.Kind, id: String) -> Bool {
        guard let shelf = shelf(kind), let place = shelf.table.place(ofID: id) else { return false }
        return !shelf.isShown[place]
    }

    func count(_ kind: XtreamShelf.Kind) -> Int { shelf(kind)?.count ?? 0 }

    /// As last counted, without reading the titles.
    func savedSummary() -> Summary? {
        guard let data = try? Data(contentsOf: summaryFile) else { return nil }
        return try? JSONDecoder().decode(Summary.self, from: data)
    }

    func summary() -> Summary {
        let folders = Set(XtreamShelf.Kind.allCases.compactMap(shelf).flatMap(\.folders.values))
        let summary = Summary(shield: shield.limited(to: folders), folders: folders, adults: adultContent(),
                              films: count(.films), series: count(.series))
        // Not the count of an open lock: the next launch starts with it shut.
        if !tables.isEmpty, summary.shield.isUp { try? JSONEncoder().encode(summary).write(to: summaryFile, options: .atomic) }
        return summary
    }

    /// The categories that hold something, in the panel's order.
    func categories(_ kind: XtreamShelf.Kind) -> [XtreamCategory] {
        guard let shelf = shelf(kind) else { return [] }
        return shelf.table.categories.indices.filter { index in
            // A title can also sit in a folder that is locked: that one is not listed.
            let isLocked = shelf.folders[shelf.table.categories[index].id].map { shield.hides([$0], isAdult: false) } ?? false
            return !isLocked && shelf.table.members[index].contains { shelf.isShown[Int($0)] }
        }
        .map { shelf.table.categories[$0] }
    }

    func decades(_ kind: XtreamShelf.Kind) -> [Int] {
        guard let shelf = shelf(kind) else { return [] }
        return Set(zip(shelf.table.years, shelf.isShown).filter { $0 > 0 && $1 }.map { Int($0.0) / 10 * 10 }).sorted(by: >)
    }

    /// Locked or not: a title already playing goes on when the lock closes.
    func title(_ kind: XtreamShelf.Kind, id: String) -> XtreamTitle? {
        guard let table = table(kind) else { return nil }
        return table.place(ofID: id).map(table.title)
    }

    /// `excluded` titles are left out (the watched ones, when only the others are wanted).
    func page(_ query: Query, excluding excluded: Set<String> = [], page: Page) -> PagedResult<XtreamTitle> {
        guard let shelf = shelf(query.kind) else { return PagedResult(items: [], total: 0, nextPage: nil) }
        if listing?.query != query || listing?.excluded != excluded { listing = (query, excluded, places(query, in: shelf, excluding: excluded)) }
        let places = listing?.places ?? [], end = page.offset + page.limit
        return PagedResult(items: shelf.titles(places.dropFirst(page.offset).prefix(page.limit)), total: places.count,
                           nextPage: end < places.count ? Page(offset: end, limit: page.limit) : nil)
    }

    /// The newest titles of every category, by its id.
    func newest(_ kind: XtreamShelf.Kind, perCategory limit: Int) -> [String: [XtreamTitle]] {
        guard let shelf = shelf(kind) else { return [:] }
        let rows = shelf.table.categories.indices.map { index in
            (shelf.table.categories[index].id, shelf.titles(shelf.table.sorted(shelf.shown(in: index), by: .addedAtDesc).prefix(limit)))
        }
        return Dictionary(rows, uniquingKeysWith: { first, _ in first })
    }

    private func places(_ query: Query, in shelf: Shelf, excluding excluded: Set<String>) -> [Int] {
        var places: [Int]
        if let category = query.category {
            places = shelf.table.categories.firstIndex { $0.id == category }.map(shelf.shown) ?? []
        } else {
            places = shelf.isShown.indices.filter { shelf.isShown[$0] }
        }
        if let decade = query.decade { places.removeAll { Int(shelf.table.years[$0]) / 10 * 10 != decade } }
        if !excluded.isEmpty {
            let left = shelf.table.places(ofIDs: excluded)
            places.removeAll(where: left.contains)
        }
        return shelf.table.sorted(places, by: query.sort)
    }

    /// Titles whose name has every word of `text`, the best match first.
    func search(_ text: String, _ kind: XtreamShelf.Kind, limit: Int) -> [XtreamTitle] {
        let query = SearchRank.normalized(text)
        guard !query.isEmpty, let shelf = shelf(kind) else { return [] }
        return shelf.titles(shelf.table.search(query, limit: limit) { shelf.isShown[$0] })
    }

    /// Others in the title's first category, the best rated first.
    func similar(to id: String, _ kind: XtreamShelf.Kind, limit: Int) -> [XtreamTitle] {
        guard let shelf = shelf(kind), let place = shelf.table.place(ofID: id), let category = shelf.table.title(place).categories.first,
              let index = shelf.table.categories.firstIndex(where: { $0.id == category }) else { return [] }
        return shelf.titles(shelf.table.sorted(shelf.shown(in: index).filter { $0 != place }, by: .ratingDesc).prefix(limit))
    }

    func random(_ kind: XtreamShelf.Kind, excluding excluded: Set<String>, limit: Int) -> [XtreamTitle] {
        guard let shelf = shelf(kind) else { return [] }
        let left = shelf.table.places(ofIDs: excluded)
        return shelf.titles(shelf.isShown.indices.filter { shelf.isShown[$0] && !left.contains($0) }.shuffled().prefix(limit))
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
