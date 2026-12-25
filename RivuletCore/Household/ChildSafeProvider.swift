// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// A server as a child sees it: the films and shows rated for their age, and nothing that changes the server.
/// Every list goes through `kept`. A title with no known rating stays out, and so do playlists, music and photos.
final class ChildSafeProvider: MediaProvider, @unchecked Sendable {
    let base: any MediaProvider
    let age: Int

    nonisolated let id: String
    nonisolated let kind: MediaProviderKind
    nonisolated let displayName: String
    var connectionState: ConnectionState { base.connectionState }

    init(_ base: any MediaProvider, age: Int) {
        self.base = base
        self.age = age
        id = base.id
        kind = base.kind
        displayName = base.displayName
    }

    /// Apart from the same server user seen by an adult, so neither's saved pages show for the other.
    var accountID: String? { "\(base.accountID ?? "")#\(age)" }
    var opensOneStream: Bool { base.opensOneStream }
    var supportsFavorites: Bool { base.supportsFavorites }
    var supportsWatchlist: Bool { false }
    var supportsPlaylists: Bool { false }

    // MARK: - What suits

    /// What each show is rated, asked once.
    private var ratings: [MediaItemRef: Task<String?, Never>] = [:]
    /// Titles already let through, which open and play without asking again.
    private var known = Set<MediaItemRef>()

    func kept(_ items: [MediaItem]) async -> [MediaItem] {
        let suited = await BoundedFanOut.map(items) { item in (item.ref, await self.suits(item)) }
        let refs = Set(suited.filter(\.1).map(\.0))
        known.formUnion(refs)
        return items.filter { refs.contains($0.ref) }
    }

    /// An episode or a season follows its show: a mild episode of a show for adults stays out.
    private func suits(_ item: MediaItem) async -> Bool {
        guard item.isMusic != true else { return false }
        let own = AgeRating.age(of: item.contentRating)
        if let own, own > age { return false }
        let show = switch item.kind {
        case .episode: item.grandparentRef
        case .season: item.parentRef
        default: nil as MediaItemRef?
        }
        guard let show else { return own != nil }
        let rating = AgeRating.age(of: await showRating(show)) ?? own
        return rating.map { $0 <= age } ?? false
    }

    private func showRating(_ show: MediaItemRef) async -> String? {
        if let asked = ratings[show] { return await asked.value }
        let base = base
        let asking = Task { () -> String? in
            guard let detail = try? await base.fullDetail(for: show) else { return nil }
            return detail.item.contentRating ?? detail.contentRating
        }
        ratings[show] = asking
        let rating = await asking.value
        // No answer may be a server out of reach for a moment.
        if rating == nil { ratings[show] = nil }
        return rating
    }

    /// Fails for a title that is not for this child, whatever led to it: a link, a widget, a queue.
    private func check(_ ref: MediaItemRef) async throws {
        guard !known.contains(ref) else { return }
        guard await !kept([try await base.fullDetail(for: ref).item]).isEmpty else { throw MediaProviderError.notFound }
    }

    // MARK: - Whole listings

    /// Read to the end before they are filtered, so the pages and the count are those of what shows.
    private var listings: [String: (reading: Task<[MediaItem], Error>, at: Date)] = [:]
    private static let listingLifetime: TimeInterval = 600
    private static let pageSize = 500

    private func listing(_ key: String, page: Page, _ read: @escaping (Page) async throws -> PagedResult<MediaItem>) async throws -> PagedResult<MediaItem> {
        let reading: Task<[MediaItem], Error>
        if let last = listings[key], Date.now.timeIntervalSince(last.at) < Self.listingLifetime {
            reading = last.reading
        } else {
            reading = Task {
                var all: [MediaItem] = [], next: Page? = Page(offset: 0, limit: Self.pageSize)
                while let page = next {
                    let result = try await read(page)
                    all += result.items
                    next = result.items.isEmpty ? nil : result.nextPage
                }
                return await kept(all)
            }
            listings[key] = (reading, .now)
        }
        do {
            let all = try await reading.value
            let end = min(page.offset + page.limit, all.count)
            return PagedResult(items: page.offset < end ? Array(all[page.offset..<end]) : [], total: all.count,
                               nextPage: end < all.count ? Page(offset: end, limit: page.limit) : nil)
        } catch {
            listings[key] = nil
            throw error
        }
    }

    /// A watched mark or a favorite changed: the listings carry them.
    private func changed() { listings = [:] }

    /// How many to ask for to have about `limit` left.
    private func asking(_ limit: Int) -> Int { max(limit, min(limit * 4, 100)) }

    private func kept(_ hubs: [MediaHub]) async -> [MediaHub] {
        var rows: [MediaHub] = []
        for hub in hubs {
            let items = await kept(hub.items)
            guard !items.isEmpty else { continue }
            rows.append(MediaHub(id: hub.id, providerID: hub.providerID, title: hub.title, style: hub.style, items: items,
                                 pagingKey: hub.pagingKey, isPromoted: hub.isPromoted))
        }
        return rows
    }

    // MARK: - Browse

    func libraries() async throws -> [MediaLibrary] {
        try await base.libraries().filter { [.movies, .shows, .mixed].contains($0.kind) && !$0.browsesByFolder }
    }

    func items(in library: MediaLibrary, sort: SortOption, page: Page) async throws -> PagedResult<MediaItem> {
        try await items(in: library, sort: sort, filter: .none, page: page)
    }

    func items(in library: MediaLibrary, sort: SortOption, filter: LibraryFilter, page: Page) async throws -> PagedResult<MediaItem> {
        try await listing("\(library.id)|\(sort)|\(filter)", page: page) { [base] in
            try await base.items(in: library, sort: sort, filter: filter, page: $0)
        }
    }

    func hubPage(_ hub: MediaHub, page: Page) async throws -> PagedResult<MediaItem> {
        try await listing("hub|\(hub.id)|\(hub.pagingKey ?? "")", page: page) { [base] in try await base.hubPage(hub, page: $0) }
    }

    func filterOptions(in library: MediaLibrary) async throws -> LibraryFilterOptions { try await base.filterOptions(in: library) }
    func sortOptions(for kind: MediaLibrary.LibraryKind) -> [LibrarySortOption] { base.sortOptions(for: kind) }

    /// The server's own page, thinner: the on-device catalog reads the total to tell whether it is up to date.
    func catalogEntries(in library: MediaLibrary, page: Page) async throws -> PagedResult<CatalogEntry> {
        let result = try await base.catalogEntries(in: library, page: page)
        let refs = Set(await kept(result.items.map(\.item)).map(\.ref))
        return PagedResult(items: result.items.filter { refs.contains($0.item.ref) }, total: result.total, nextPage: result.nextPage)
    }

    func children(of itemRef: MediaItemRef) async throws -> [MediaItem] { await kept(try await base.children(of: itemRef)) }

    func shuffledItems(in library: MediaLibrary, unwatchedOnly: Bool, limit: Int) async throws -> [MediaItem] {
        await kept(try await base.shuffledItems(in: library, unwatchedOnly: unwatchedOnly, limit: limit))
    }

    func search(_ query: String) async throws -> [MediaItem] { await kept(try await base.search(query)) }

    func search(_ query: String, inLibraries libraryIDs: [String]) async throws -> [MediaItem] {
        await kept(try await base.search(query, inLibraries: libraryIDs))
    }

    func searchHits(_ query: String, inLibraries libraryIDs: [String]?) async throws -> SearchHits {
        var hits = try await base.searchHits(query, inLibraries: libraryIDs)
        hits.titles = await kept(hits.titles)
        var shelves: [SearchShelf] = []
        for var shelf in hits.shelves {
            shelf.items = await kept(shelf.items)
            if !shelf.items.isEmpty { shelves.append(shelf) }
        }
        hits.shelves = shelves
        return hits
    }

    func filmography(of person: MediaPerson) async throws -> [FilmographyEntry] {
        let entries = try await base.filmography(of: person)
        let refs = Set(await kept(entries.map(\.item)).map(\.ref))
        return entries.filter { refs.contains($0.item.ref) }
    }

    func biography(of person: MediaPerson) async -> String? { await base.biography(of: person) }

    func related(for ref: MediaItemRef, kind: MediaKind) async throws -> RelatedContent {
        let related = try await base.related(for: ref, kind: kind)
        let members = await kept(related.collection?.members ?? [])
        return RelatedContent(items: await kept(related.items), collection: members.isEmpty ? nil : related.collection.map {
            CollectionRow(title: $0.title, members: members, collection: nil)
        })
    }

    func moreLikeThis(for ref: MediaItemRef, kind: MediaKind) async throws -> [MediaItem] {
        await kept(try await base.moreLikeThis(for: ref, kind: kind))
    }

    func allEpisodes(of showRef: MediaItemRef) async throws -> [MediaItem] { await kept(try await base.allEpisodes(of: showRef)) }
    func strayEpisodes(of showRef: MediaItemRef) async -> [MediaItem] { await kept(await base.strayEpisodes(of: showRef)) }

    func listsEpisodesWithoutFiles(of showRef: MediaItemRef, seasonNumber: Int?) async -> Bool {
        await base.listsEpisodesWithoutFiles(of: showRef, seasonNumber: seasonNumber)
    }

    func collections(in library: MediaLibrary) async throws -> [MediaItem] { await kept(try await base.collections(in: library)) }
    func collectionItems(_ collection: MediaItemRef) async throws -> [MediaItem] { await kept(try await base.collectionItems(collection)) }

    // MARK: - Home

    func continueWatching(limit: Int) async throws -> [MediaItem] {
        Array(await kept(try await base.continueWatching(limit: asking(limit))).prefix(limit))
    }

    func recentlyAdded(limit: Int) async throws -> [MediaItem] {
        Array(await kept(try await base.recentlyAdded(limit: asking(limit))).prefix(limit))
    }

    func hubs() async throws -> [MediaHub] { await kept(try await base.hubs()) }
    func hubs(in library: MediaLibrary) async throws -> [MediaHub] { await kept(try await base.hubs(in: library)) }

    func promotedHubs(in libraries: [MediaLibrary]) async throws -> [String: [MediaHub]] {
        var rows: [String: [MediaHub]] = [:]
        for (id, hubs) in try await base.promotedHubs(in: libraries) { rows[id] = await kept(hubs) }
        return rows
    }

    func recentlyAddedHub(in library: MediaLibrary) async throws -> MediaHub? {
        guard let hub = try await base.recentlyAddedHub(in: library) else { return nil }
        return await kept([hub]).first
    }

    func favorites(in library: MediaLibrary, limit: Int) async throws -> [MediaItem] {
        await kept(try await base.favorites(in: library, limit: limit))
    }

    func trending(in library: MediaLibrary, from trending: [TMDBListItem], limit: Int) async throws -> [MediaItem] {
        await kept(try await base.trending(in: library, from: trending, limit: limit))
    }

    func ownedItems(matching titles: [TitleMatch], limit: Int) async throws -> [MediaItem] {
        await kept(try await base.ownedItems(matching: titles, limit: limit))
    }

    func imageURL(_ url: URL, width: Int, height: Int) -> URL { base.imageURL(url, width: width, height: height) }
    func logoURL(for item: MediaItem) async -> URL? { await base.logoURL(for: item) }
    func showIdentityKeys(for showIDs: [String]) async -> [String: [String]] { await base.showIdentityKeys(for: showIDs) }

    // MARK: - Detail and playback

    func fullDetail(for itemRef: MediaItemRef) async throws -> MediaItemDetail {
        let detail = try await base.fullDetail(for: itemRef)
        if !known.contains(itemRef), await kept([detail.item]).isEmpty { throw MediaProviderError.notFound }
        return detail
    }

    func themeVideoURL(for itemRef: MediaItemRef) async throws -> URL? { try await base.themeVideoURL(for: itemRef) }
    func themeSong(for itemRef: MediaItemRef) async throws -> ThemeSong? { try await base.themeSong(for: itemRef) }
    func contentAdvisory(for ref: MediaItemRef) async throws -> ContentAdvisory? { try await base.contentAdvisory(for: ref) }

    func resolveStream(for itemRef: MediaItemRef, sourceID: String?, maxBitrate: Int?) async throws -> StreamInfo {
        try await check(itemRef)
        return try await base.resolveStream(for: itemRef, sourceID: sourceID, maxBitrate: maxBitrate)
    }

    func resolveStream(for itemRef: MediaItemRef, sourceID: String?, maxBitrate: Int?, startTime: TimeInterval) async throws -> StreamInfo {
        try await check(itemRef)
        return try await base.resolveStream(for: itemRef, sourceID: sourceID, maxBitrate: maxBitrate, startTime: startTime)
    }

    func transcodeStream(for itemRef: MediaItemRef, sourceID: String?, startTime: TimeInterval, maxBitrate: Int?,
                         audioStreamIndex: Int?, subtitleStreamIndex: Int?) async throws -> StreamInfo {
        try await check(itemRef)
        return try await base.transcodeStream(for: itemRef, sourceID: sourceID, startTime: startTime, maxBitrate: maxBitrate,
                                              audioStreamIndex: audioStreamIndex, subtitleStreamIndex: subtitleStreamIndex)
    }

    func progressReporter(for itemRef: MediaItemRef, sourceID: String?, playSessionID: String?) -> any ProgressReporter {
        changed()
        return base.progressReporter(for: itemRef, sourceID: sourceID, playSessionID: playSessionID)
    }

    func playbackExtras(for itemRef: MediaItemRef, sourceID: String?) async -> PlaybackExtras {
        await base.playbackExtras(for: itemRef, sourceID: sourceID)
    }

    func scrubPreviews(for itemRef: MediaItemRef, sourceID: String?) async -> (any ScrubPreviewSource)? {
        await base.scrubPreviews(for: itemRef, sourceID: sourceID)
    }

    func setSelectedAudioTrack(_ trackID: String, source sourceID: String, of itemRef: MediaItemRef) async throws {
        try await base.setSelectedAudioTrack(trackID, source: sourceID, of: itemRef)
    }

    func setSelectedSubtitleTrack(_ trackID: String?, source sourceID: String, of itemRef: MediaItemRef) async throws {
        try await base.setSelectedSubtitleTrack(trackID, source: sourceID, of: itemRef)
    }

    // MARK: - Their own marks

    func markPlayed(_ itemRef: MediaItemRef) async throws { try await base.markPlayed(itemRef); changed() }
    func markUnplayed(_ itemRef: MediaItemRef) async throws { try await base.markUnplayed(itemRef); changed() }
    func updateProgress(_ itemRef: MediaItemRef, position: TimeInterval) async throws {
        try await base.updateProgress(itemRef, position: position)
        changed()
    }
    func removeFromContinueWatching(_ item: MediaItem) async throws { try await base.removeFromContinueWatching(item); changed() }
    func canRemoveFromContinueWatching(_ item: MediaItem) -> Bool { base.canRemoveFromContinueWatching(item) }
    func setFavorite(_ favorite: Bool, for ref: MediaItemRef) async throws { try await base.setFavorite(favorite, for: ref); changed() }

    // MARK: - Not a child's

    func isOnWatchlist(_ ref: MediaItemRef) async -> Bool { false }
    func addToWatchlist(_ ref: MediaItemRef) async throws { throw MediaProviderError.unauthorized }
    func removeFromWatchlist(_ ref: MediaItemRef) async throws { throw MediaProviderError.unauthorized }
    func canRefreshMetadata() async -> Bool { false }
    func canDeleteMedia() async -> Bool { false }
    func deleteMedia(_ itemRef: MediaItemRef) async throws { throw MediaProviderError.unauthorized }

    // MARK: - Downloads

    func canDownloadMedia() async throws -> Bool { try await base.canDownloadMedia() }
    func downloadSource(for itemRef: MediaItemRef, sourceID: String?) async throws -> DownloadSource {
        try await check(itemRef)
        return try await base.downloadSource(for: itemRef, sourceID: sourceID)
    }
}

extension MediaProvider {
    /// The server's own user id. `accountID` also tells a child's view of that user apart.
    var serverUserID: String? { (self as? ChildSafeProvider)?.base.accountID ?? accountID }
}
