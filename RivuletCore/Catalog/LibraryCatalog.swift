// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import Foundation

/// Every signed-in server's movies and shows, kept on the device so a search answers as fast as
/// it is typed. Read from disk at launch, then brought up to date from the servers.
@MainActor
final class LibraryCatalog: ObservableObject {
    private struct Loaded {
        let key: String
        /// The libraries without their titles, which are in `entries`, one library after the other.
        let libraries: [(library: CatalogSnapshot.Library, count: Int)]
        /// Every title, which `index` numbers.
        var entries: [CatalogEntry]
        var index: CatalogIndex
        /// False while `index` is an empty stand-in.
        var isIndexed = false
        var checkedAt: Date?

        /// The libraries with their titles, by id.
        var stored: [String: CatalogSnapshot.Library] {
            var start = 0
            var stored: [String: CatalogSnapshot.Library] = [:]
            for (library, count) in libraries {
                var library = library
                library.entries = Array(entries[start..<start + count])
                stored[library.id] = library
                start += count
            }
            return stored
        }
    }

    /// Bumps when titles change, so an open search or page reads them again.
    @Published private(set) var revision = 0
    /// As `revision`, but not for a new search index, which leaves the collections as they are.
    private var titlesRevision = 0
    /// A download or a check is under way.
    @Published private(set) var isSyncing = false
    /// How far the first download of a library is; nil at any other time.
    @Published private(set) var progress: Progress?
    /// Servers that did not give all their titles. The next sync asks for the rest.
    @Published private(set) var unfinished: Set<String> = []

    nonisolated struct Progress: Equatable, Sendable {
        let library: String
        let read: Int
        let total: Int
    }

    private let files: CatalogFiles
    /// Nil when the app cannot ask where titles stream.
    let guide: StreamingGuide?
    private var keyObserver: AnyCancellable?
    private var catalogs: [String: Loaded] = [:]
    private var openings: [String: Task<Void, Never>] = [:]
    /// How many requests the viewer waits for.
    private var waiting = 0
    private var syncing: Task<Void, Never>?
    /// What `syncing` was started for.
    private var syncedLibraries: [String: [MediaLibrary]] = [:]
    /// The collections last asked for: two pages show them, and a large library takes a while to sort.
    private var collections: (request: CollectionsRequest, answer: Task<SmartCollections, Never>)?

    private struct CollectionsRequest: Equatable {
        let revision: Int
        let providerOrder: [String]
        let hiddenLibraries: Set<String>
    }

    /// A library is downloaded again past this age even when its count is the same: titles get edited and watched.
    private nonisolated static let maxAge: TimeInterval = 6 * 3600
    /// Counts are asked at most this often.
    private static let checkInterval: TimeInterval = 15 * 60
    private static let pageSize = 300
    /// The download never stops for longer, however many pages the viewer opens.
    private static let longestWait: Duration = .seconds(30)
    /// A page a slow server fails to send in time is asked again, shorter, this many times in all.
    private static let pageAttempts = 3
    private let retryDelay: Duration
    /// A first download is shown and saved this often, so closing the app loses little of it.
    private let checkpointInterval: Duration

    init(files: CatalogFiles = CatalogFiles(), guide: StreamingGuide? = nil,
         retryDelay: Duration = .seconds(2), checkpointInterval: Duration = .seconds(20)) {
        self.files = files
        self.guide = guide
        self.retryDelay = retryDelay
        self.checkpointInterval = checkpointInterval
        keyObserver = NotificationCenter.default.publisher(for: .tmdbKeyChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.titlesChanged()
                self?.updateStreaming()
            }
    }

    private func titlesChanged() {
        titlesRevision += 1
        revision += 1
    }

    // MARK: - Search

    /// The titles, people and genres matching `query`, servers in the order given.
    func search(_ query: String, providerOrder: [String]) async -> SearchHits {
        let searched = providerOrder.compactMap { catalogs[$0] }.map { ($0.index, $0.entries) }
        return await Self.offMain {
            searched.reduce(into: SearchHits()) { hits, catalog in
                let found = catalog.0.search(query, in: catalog.1)
                hits.titles += found.titles
                hits.people += found.people
                hits.shelves += found.shelves
            }
        }
    }

    /// The collections the titles make, less those of `hiddenLibraries` (`SidebarLibraryVisibility` keys).
    func smartCollections(providerOrder: [String], hiddenLibraries: Set<String>) async -> SmartCollections {
        let request = CollectionsRequest(revision: titlesRevision, providerOrder: providerOrder, hiddenLibraries: hiddenLibraries)
        if let collections, collections.request == request { return await collections.answer.value }
        let entries = providerOrder.compactMap { catalogs[$0]?.entries }
        let answer = Task {
            let streaming = await guide?.platforms() ?? [:]
            return await Self.offMain {
                SmartCollections(entries.joined().filter { entry in
                    guard let libraryID = entry.item.libraryID else { return true }
                    return !hiddenLibraries.contains(SidebarLibraryVisibility.key(providerID: entry.item.ref.providerID, libraryID: libraryID))
                }, streaming: streaming)
            }
        }
        collections = (request, answer)
        return await answer.value
    }

    /// Brings up to date where the titles stream, the newest first. Only the pages that show it need it, so they ask.
    func updateStreaming() {
        guard let guide else { return }
        let entries = catalogs.values.map(\.entries)
        Task {
            let titles = await Self.offMain {
                entries.joined().sorted { ($0.item.year ?? 0) > ($1.item.year ?? 0) }.compactMap { StreamingGuide.Title($0.item) }
            }
            guide.update(titles) { [weak self] in self?.titlesChanged() }
        }
    }

    // MARK: - A library's list

    /// The first titles of a library in this order, from the device alone. Nil until it holds them all.
    func titles(in library: MediaLibrary, of provider: any MediaProvider, sort: LibrarySortOption, limit: Int) async -> [MediaItem]? {
        guard provider.kind != .iptv else { return nil }
        await open(provider)
        guard let catalog = catalogs[provider.id], catalog.key == Self.accountKey(provider),
              let position = catalog.libraries.firstIndex(where: { $0.library.id == library.id }),
              catalog.libraries[position].library.isComplete else { return nil }
        let start = catalog.libraries[..<position].reduce(0) { $0 + $1.count }
        let entries = catalog.entries[start..<start + catalog.libraries[position].count]
        return await Self.offMain {
            Array(entries.map(\.item).sorted { MergedTitles.precedes($0, $1, sort: sort) }.prefix(limit))
        }
    }

    /// Something the viewer waits for is asked of a server: the download, which can wait, lets it pass.
    func holdDownload() { waiting += 1 }
    func resumeDownload() { waiting -= 1 }

    private func giveWay() async {
        let start = ContinuousClock.now
        while waiting > 0, !Task.isCancelled, ContinuousClock.now - start < Self.longestWait { try? await Task.sleep(for: .milliseconds(200)) }
    }

    /// Reads what the disk has of this server, once.
    private func open(_ provider: any MediaProvider) async {
        guard catalogs[provider.id] == nil else { return }
        let (files, key) = (files, Self.accountKey(provider))
        let opening = openings[key] ?? Task {
            if let stored = await Self.offMain({ files.load(key) }) { await show(stored, providerID: provider.id, key: key) }
            openings[key] = nil
        }
        openings[key] = opening
        await opening.value
    }

    // MARK: - Keeping up to date

    /// Loads and refreshes these servers' catalogs in the background; others are let go. While one
    /// runs, a call for the same libraries leaves it be, and any other starts over.
    func sync(providers: [any MediaProvider], libraries: [MediaLibrary]) {
        let wanted = Dictionary(providers.map { provider in
            (Self.accountKey(provider), libraries.filter { $0.providerID == provider.id })
        }, uniquingKeysWith: { first, _ in first })
        let running = syncing
        if running != nil, wanted == syncedLibraries { return }
        running?.cancel()
        syncedLibraries = wanted
        isSyncing = true
        syncing = Task {
            await running?.value
            guard !Task.isCancelled else { return }
            await update(providers: providers, libraries: libraries)
            progress = nil
            if !Task.isCancelled {
                syncing = nil
                isSyncing = false
            }
        }
    }

    /// The server and the account on it: two Plex Home profiles see different titles, and only
    /// their tokens tell them apart.
    static func accountKey(_ provider: any MediaProvider) -> String {
        guard let plex = provider as? PlexProvider else { return provider.sessionKey }
        return "\(plex.id)|\(plex.authToken)"
    }

    /// Waits for the sync under way, if any.
    func waitForSync() async { await syncing?.value }

    private func update(providers: [any MediaProvider], libraries: [MediaLibrary]) async {
        let keys = Dictionary(providers.map { ($0.id, Self.accountKey($0)) }, uniquingKeysWith: { first, _ in first })
        let count = catalogs.count
        catalogs = catalogs.filter { keys[$0.key] == $0.value.key }
        if catalogs.count != count { titlesChanged() }
        unfinished.formIntersection(keys.keys)
        let files = files
        for provider in providers {
            await open(provider)
            let videos = libraries.filter { $0.providerID == provider.id && [.movies, .shows, .mixed].contains($0.kind) }
            // No libraries is a server that has not answered, not an empty one.
            if !videos.isEmpty { await refresh(provider, libraries: videos) }
            if Task.isCancelled { return }
        }
        await Self.offMain { files.removeExpired() }
    }

    private func refresh(_ provider: any MediaProvider, libraries: [MediaLibrary]) async {
        let old = catalogs[provider.id]
        let isSameList = Set((old?.libraries ?? []).map(\.library.id)) == Set(libraries.map(\.id))
        if isSameList, let checkedAt = old?.checkedAt, Date.now.timeIntervalSince(checkedAt) < Self.checkInterval { return }
        let known = old?.stored ?? [:]

        var fresh = CatalogSnapshot()
        var changed = !isSameList
        var failed = false
        var savedAt = ContinuousClock.now
        for (position, library) in libraries.enumerated() {
            let stored = known[library.id]
            if let stored, stored.isComplete {
                do {
                    if try await Self.isCurrent(stored, library: library, provider: provider) {
                        fresh.libraries.append(stored)
                        continue
                    }
                } catch {
                    if Task.isCancelled { return }
                    failed = true
                    fresh.libraries.append(stored)
                    continue
                }
            }
            // The first download of a large library takes a while: it is searchable, and kept, as it lands.
            let isFirst = stored?.isComplete != true
            let result = await download(library, from: provider, resuming: isFirst ? stored : nil, attempts: failed ? 1 : Self.pageAttempts) { partial in
                guard isFirst else { return }
                progress = Progress(library: library.title, read: partial.entries.count, total: partial.total)
                guard ContinuousClock.now - savedAt >= checkpointInterval else { return }
                let waiting = libraries[(position + 1)...].compactMap { known[$0.id] }
                await keep(CatalogSnapshot(libraries: fresh.libraries + [partial] + waiting), of: provider)
                savedAt = .now
            }
            if Task.isCancelled { return }
            if !result.isComplete { failed = true }
            if result.isComplete || isFirst {
                fresh.libraries.append(result)
                changed = true
            } else if let stored {
                fresh.libraries.append(stored)
            }
        }
        progress = nil
        if changed, fresh.libraries.contains(where: { $0.isComplete || !$0.entries.isEmpty }) { await keep(fresh, of: provider) }
        if failed {
            unfinished.insert(provider.id)
        } else {
            unfinished.remove(provider.id)
            catalogs[provider.id]?.checkedAt = .now
        }
    }

    /// Shows the snapshot and writes it to disk.
    private func keep(_ snapshot: CatalogSnapshot, of provider: any MediaProvider) async {
        let (files, key) = (files, Self.accountKey(provider))
        await show(snapshot, providerID: provider.id, key: key)
        guard !Task.isCancelled else { return }
        await Self.offMain { try? files.save(snapshot, key: key) }
    }

    private nonisolated static func isCurrent(_ stored: CatalogSnapshot.Library, library: MediaLibrary,
                                              provider: any MediaProvider) async throws -> Bool {
        guard Date.now.timeIntervalSince(stored.fetchedAt) < maxAge else { return false }
        return try await provider.catalogEntries(in: library, page: Page(offset: 0, limit: 1)).total == stored.total
    }

    /// Every title of the library, a page at a time so a large one does not weigh on the server,
    /// going on from where `stored` stopped. What it read so far when the server gives up.
    private func download(_ library: MediaLibrary, from provider: any MediaProvider, resuming stored: CatalogSnapshot.Library?,
                          attempts: Int, onPage: (CatalogSnapshot.Library) async -> Void) async -> CatalogSnapshot.Library {
        var result = stored ?? CatalogSnapshot.Library(id: library.id, fetchedAt: .now, nextOffset: 0)
        var seen = Set(result.entries.map(\.item.ref))
        var pool = CreditPool()
        var limit = Self.pageSize
        var failures = 0
        while let offset = result.nextOffset, !Task.isCancelled {
            await giveWay()
            guard let page = try? await provider.catalogEntries(in: library, page: Page(offset: offset, limit: limit)) else {
                failures += 1
                guard failures < attempts else { break }
                limit = max(limit / 3, 30)
                try? await Task.sleep(for: retryDelay)
                continue
            }
            failures = 0
            for var entry in page.items where [.movie, .show].contains(entry.item.kind) && seen.insert(entry.item.ref).inserted {
                entry.item.libraryID = library.id
                entry.credits = pool.share(CatalogCredit.capped(entry.credits))
                result.entries.append(entry)
            }
            result.total = page.total
            // An empty page means the server's count overstated.
            result.nextOffset = page.items.isEmpty ? nil : page.nextPage?.offset
            await onPage(result)
        }
        return result
    }

    private func show(_ snapshot: CatalogSnapshot, providerID: String, key: String) async {
        let (libraries, entries) = await Self.offMain {
            let entries = snapshot.entries
            let libraries = snapshot.libraries.map { library in
                var bare = library
                bare.entries = []
                return (library: bare, count: library.entries.count)
            }
            return (libraries, entries)
        }
        // The collections need no index, which takes longer than all the rest.
        if catalogs[providerID] == nil, !Task.isCancelled {
            catalogs[providerID] = Loaded(key: key, libraries: libraries, entries: entries, index: CatalogIndex([]))
            titlesChanged()
        }
        let index = await Self.offMain { CatalogIndex(entries) }
        guard !Task.isCancelled else { return }
        let isIndexOnly = catalogs[providerID]?.isIndexed == false
        catalogs[providerID] = Loaded(key: key, libraries: libraries, entries: entries, index: index,
                                      isIndexed: true, checkedAt: catalogs[providerID]?.checkedAt)
        if isIndexOnly { revision += 1 } else { titlesChanged() }
    }

    /// Puts a title just read from its server in place of the stored one, for its watched and
    /// favorite marks. Kept until the next download; the file is left as it is.
    func replace(_ item: MediaItem) {
        guard let position = catalogs[item.ref.providerID]?.entries.firstIndex(where: { $0.item.ref == item.ref }),
              var stored = catalogs[item.ref.providerID]?.entries[position], stored.item.userState != item.userState
                || stored.item.childProgress != item.childProgress else { return }
        let libraryID = stored.item.libraryID
        stored.item = item
        stored.item.libraryID = libraryID
        catalogs[item.ref.providerID]?.entries[position] = stored
        titlesChanged()
    }

    private nonisolated static func offMain<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        let task = Task.detached(priority: .userInitiated, operation: work)
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }
}
