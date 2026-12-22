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
        var snapshot: CatalogSnapshot
        /// The snapshot's entries in one list, which `index` numbers.
        var entries: [CatalogEntry]
        var index: CatalogIndex
        var checkedAt: Date?
    }

    /// Bumps when titles change, so an open search or page reads them again.
    @Published private(set) var revision = 0
    /// A download or a check is under way.
    @Published private(set) var isSyncing = false

    private let files: CatalogFiles
    /// Nil when the app cannot ask where titles stream.
    let guide: StreamingGuide?
    private var catalogs: [String: Loaded] = [:]
    private var syncing: Task<Void, Never>?
    /// What `syncing` was started for.
    private var syncedLibraries: [String: [MediaLibrary]] = [:]

    /// A library is downloaded again past this age even when its count is the same: titles get edited and watched.
    private nonisolated static let maxAge: TimeInterval = 6 * 3600
    /// Counts are asked at most this often.
    private static let checkInterval: TimeInterval = 15 * 60
    private nonisolated static let pageSize = 300

    init(files: CatalogFiles = CatalogFiles(), guide: StreamingGuide? = nil) {
        self.files = files
        self.guide = guide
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
        let entries = providerOrder.compactMap { catalogs[$0]?.entries }
        let streaming = await guide?.platforms() ?? [:]
        return await Self.offMain {
            SmartCollections(entries.joined().filter { entry in
                guard let libraryID = entry.item.libraryID else { return true }
                return !hiddenLibraries.contains(SidebarLibraryVisibility.key(providerID: entry.item.ref.providerID, libraryID: libraryID))
            }, streaming: streaming)
        }
    }

    /// Brings up to date where the titles stream. Only the Collections page needs it, so it asks.
    func updateStreaming() {
        guide?.update(catalogs.values.flatMap { $0.entries.compactMap { StreamingGuide.Title($0.item) } }) { [weak self] in
            self?.revision += 1
        }
    }

    // MARK: - Keeping up to date

    /// Loads and refreshes these servers' catalogs in the background; others are let go. While one
    /// runs, a call for the same libraries leaves it be, and any other starts over.
    func sync(providers: [any MediaProvider], libraries: [MediaLibrary]) {
        let wanted = Dictionary(providers.map { provider in
            (Self.key(provider), libraries.filter { $0.providerID == provider.id })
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
            if !Task.isCancelled {
                syncing = nil
                isSyncing = false
            }
        }
    }

    /// The server and the account on it: two Plex Home profiles see different titles, and only
    /// their tokens tell them apart.
    private static func key(_ provider: any MediaProvider) -> String {
        guard let plex = provider as? PlexProvider else { return provider.sessionKey }
        return "\(plex.id)|\(plex.authToken)"
    }

    /// Waits for the sync under way, if any.
    func waitForSync() async { await syncing?.value }

    private func update(providers: [any MediaProvider], libraries: [MediaLibrary]) async {
        let keys = Dictionary(providers.map { ($0.id, Self.key($0)) }, uniquingKeysWith: { first, _ in first })
        let count = catalogs.count
        catalogs = catalogs.filter { keys[$0.key] == $0.value.key }
        if catalogs.count != count { revision += 1 }
        let files = files
        for provider in providers {
            let key = Self.key(provider)
            if catalogs[provider.id] == nil, let stored = await Self.offMain({ files.load(key) }), !Task.isCancelled {
                await show(stored, providerID: provider.id, key: key)
            }
            let videos = libraries.filter { $0.providerID == provider.id && [.movies, .shows, .mixed].contains($0.kind) }
            // No libraries is a server that has not answered, not an empty one.
            if !videos.isEmpty { await refresh(provider, libraries: videos) }
            if Task.isCancelled { return }
        }
        await Self.offMain { files.removeExpired() }
    }

    private func refresh(_ provider: any MediaProvider, libraries: [MediaLibrary]) async {
        let old = catalogs[provider.id]
        let known = Dictionary((old?.snapshot.libraries ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let isSameList = Set(known.keys) == Set(libraries.map(\.id))
        if isSameList, let checkedAt = old?.checkedAt, Date.now.timeIntervalSince(checkedAt) < Self.checkInterval { return }

        var fresh = CatalogSnapshot()
        var changed = !isSameList
        var failed = false
        for library in libraries {
            let stored = known[library.id]
            do {
                if let stored, try await Self.isCurrent(stored, library: library, provider: provider) {
                    fresh.libraries.append(stored)
                } else {
                    fresh.libraries.append(try await Self.download(library, from: provider))
                    changed = true
                    // The first download can take a while: each library is searchable as it lands.
                    if old == nil { await show(fresh, providerID: provider.id, key: Self.key(provider)) }
                }
            } catch {
                if Task.isCancelled { return }
                failed = true
                if let stored { fresh.libraries.append(stored) }
            }
        }
        if changed, !fresh.libraries.isEmpty {
            await show(fresh, providerID: provider.id, key: Self.key(provider))
            let (files, snapshot, key) = (files, fresh, Self.key(provider))
            await Self.offMain { try? files.save(snapshot, key: key) }
        }
        if !failed { catalogs[provider.id]?.checkedAt = .now }
    }

    private nonisolated static func isCurrent(_ stored: CatalogSnapshot.Library, library: MediaLibrary,
                                              provider: any MediaProvider) async throws -> Bool {
        guard Date.now.timeIntervalSince(stored.fetchedAt) < maxAge else { return false }
        return try await provider.catalogEntries(in: library, page: Page(offset: 0, limit: 1)).total == stored.total
    }

    /// Every title of the library, a page at a time so a large one does not weigh on the server.
    private nonisolated static func download(_ library: MediaLibrary, from provider: any MediaProvider) async throws -> CatalogSnapshot.Library {
        var entries: [CatalogEntry] = []
        var seen = Set<MediaItemRef>()
        var total = 0
        var next: Page? = Page(offset: 0, limit: pageSize)
        while let page = next {
            try Task.checkCancellation()
            let result = try await provider.catalogEntries(in: library, page: page)
            for var entry in result.items where [.movie, .show].contains(entry.item.kind) && seen.insert(entry.item.ref).inserted {
                entry.item.libraryID = library.id
                entry.credits = CatalogCredit.capped(entry.credits)
                entries.append(entry)
            }
            total = result.total
            // An empty page means the server's count overstated.
            next = result.items.isEmpty ? nil : result.nextPage
        }
        return CatalogSnapshot.Library(id: library.id, total: total, fetchedAt: .now, entries: entries)
    }

    private func show(_ snapshot: CatalogSnapshot, providerID: String, key: String) async {
        let (entries, index) = await Self.offMain {
            let entries = snapshot.entries
            return (entries, CatalogIndex(entries))
        }
        guard !Task.isCancelled else { return }
        catalogs[providerID] = Loaded(key: key, snapshot: snapshot, entries: entries, index: index,
                                      checkedAt: catalogs[providerID]?.checkedAt)
        revision += 1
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
        revision += 1
    }

    private nonisolated static func offMain<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        let task = Task.detached(priority: .userInitiated, operation: work)
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }
}
