// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

//  The films and series of an Xtream subscription behind the same seam as Plex, Jellyfin and Emby, so the
//  library page, the detail page, search and the player show them as any other title.
//  A panel has no users: what was watched is kept on the device (`XtreamWatchStore`).

import Foundation

final class XtreamMediaProvider: MediaProvider, @unchecked Sendable {
    nonisolated let id: String
    nonisolated let kind: MediaProviderKind = .iptv
    nonisolated let displayName: String
    let connectionState: ConnectionState = .connected
    let supportsWatchlist = false
    let opensOneStream = true

    let catalog: XtreamCatalog
    private let service: XtreamService
    private let watchStore: XtreamWatchStore
    private let map: XtreamMapper
    private let adultLock: AdultLock

    /// Titles in a row, and similar ones under a title.
    private static let rowLength = 20
    private static let searchLimit = 40

    init(name: String, sourceName: String, service: XtreamService, catalog: XtreamCatalog, watchStore: XtreamWatchStore = .shared,
         adultLock: AdultLock = .shared) {
        id = "\(MediaProviderKind.iptv.rawValue):\(name)"
        displayName = sourceName
        self.service = service
        self.catalog = catalog
        self.watchStore = watchStore
        self.adultLock = adultLock
        map = XtreamMapper(providerID: id)
    }

    // MARK: Adult lock

    /// Every list goes through here first, so none shows what the lock hides.
    private func prepare() async throws {
        try await catalog.load()
        await hideLocked()
    }

    private func hideLocked() async {
        adultLock.note(await catalog.adultContent(), from: id)
        await catalog.show(through: adultLock.shield)
    }

    /// The folders that are not hidden, for the page that marks them.
    func visibleFolders() async -> [ChannelFolder] {
        await hideLocked()
        return await catalog.visibleFolders()
    }

    private func visible(_ items: [MediaItem]) async -> [MediaItem] {
        var kept: [MediaItem] = []
        for item in items {
            let isHidden = switch XtreamItemID((item.grandparentRef ?? item.ref).itemID) {
            case .film(let id): await catalog.isHidden(.films, id: id)
            case .show(let id): await catalog.isHidden(.series, id: id)
            default: false
            }
            if !isHidden { kept.append(item) }
        }
        return kept
    }

    // MARK: Libraries

    func library(_ kind: XtreamShelf.Kind) -> MediaLibrary {
        MediaLibrary(id: kind.rawValue, providerID: id,
                     title: kind == .films ? String(localized: "Movies") : String(localized: "TV Shows"),
                     kind: kind == .films ? .movies : .shows, isPinnedToHome: false)
    }

    /// How much there is to show. Reads the lists only when that is not known from last time.
    func summary() async throws -> XtreamCatalog.Summary {
        if let known = await catalog.savedSummary() {
            adultLock.note(known.adults, from: id)
            if known.counts(under: adultLock.shield) { return known }
        }
        try await prepare()
        return await catalog.summary()
    }

    /// The halves that hold something: some subscriptions have films and no series.
    func libraries() async throws -> [MediaLibrary] {
        try await prepare()
        var found: [MediaLibrary] = []
        for kind in XtreamShelf.Kind.allCases where await catalog.count(kind) > 0 { found.append(library(kind)) }
        return found
    }

    private func shelf(_ library: MediaLibrary) throws -> XtreamShelf.Kind {
        guard let kind = XtreamShelf.Kind(rawValue: library.id) else { throw MediaProviderError.notFound }
        return kind
    }

    func items(in library: MediaLibrary, sort: SortOption, page: Page) async throws -> PagedResult<MediaItem> {
        try await items(in: library, sort: sort, filter: .none, page: page)
    }

    func items(in library: MediaLibrary, sort: SortOption, filter: LibraryFilter, page: Page) async throws -> PagedResult<MediaItem> {
        let kind = try shelf(library)
        return try await listing(XtreamCatalog.Query(kind: kind, sort: sort, category: filter.genre?.id, decade: filter.decade),
                                 excluding: filter.unwatchedOnly ? playedIDs(kind) : [], page: page)
    }

    /// The panel's own folders stand where a server has genres.
    func filterOptions(in library: MediaLibrary) async throws -> LibraryFilterOptions {
        let kind = try shelf(library)
        try await prepare()
        return LibraryFilterOptions(genres: await catalog.categories(kind).map { LibraryGenre(id: $0.id, name: $0.name) },
                                    decades: await catalog.decades(kind))
    }

    private func listing(_ query: XtreamCatalog.Query, excluding excluded: Set<String> = [], page: Page) async throws -> PagedResult<MediaItem> {
        try await prepare()
        let found = await catalog.page(query, excluding: excluded, page: page)
        return PagedResult(items: items(found.items, query.kind), total: found.total, nextPage: found.nextPage)
    }

    private func items(_ titles: [XtreamTitle], _ kind: XtreamShelf.Kind) -> [MediaItem] {
        let state = watchStore.state
        return titles.map { state.applied(to: map.item($0, kind)) }
    }

    /// The panel's ids of the watched films or series.
    private func playedIDs(_ kind: XtreamShelf.Kind) -> Set<String> {
        Set(watchStore.state.playedIDs(id).compactMap { itemID in
            switch XtreamItemID(itemID) {
            case .film(let id) where kind == .films: id
            case .show(let id) where kind == .series: id
            default: nil
            }
        })
    }

    func shuffledItems(in library: MediaLibrary, unwatchedOnly: Bool, limit: Int) async throws -> [MediaItem] {
        let kind = try shelf(library)
        try await prepare()
        let excluded = unwatchedOnly ? playedIDs(kind) : []
        guard kind == .series else { return items(await catalog.random(.films, excluding: excluded, limit: limit), .films) }
        // Episodes come one request a series, so a few series stand for all of them.
        var episodes: [MediaItem] = []
        for title in await catalog.random(.series, excluding: excluded, limit: 5) {
            episodes += (try? await self.episodes(ofShow: title.id)) ?? []
        }
        return Array(episodes.filter { !unwatchedOnly || !$0.userState.isPlayed }.shuffled().prefix(limit))
    }

    // MARK: Rows

    /// Continue Watching, the newest, then a row for each of the panel's folders.
    func hubs(in library: MediaLibrary) async throws -> [MediaHub] {
        let kind = try shelf(library)
        try await prepare()
        let underWay = await visible(watchStore.state.continueWatching(id, kind == .films ? .movie : .episode))
        var rows = [MediaHub(id: "\(library.id).continueWatching", providerID: id, title: String(localized: "Continue Watching"),
                             style: .shelf, items: underWay)]
        if let recent = try await recentlyAddedHub(in: library) { rows.append(recent) }
        let newest = await catalog.newest(kind, perCategory: Self.rowLength)
        for category in await catalog.categories(kind) {
            rows.append(row(category.name, kind, category: category.id, items(newest[category.id] ?? [], kind)))
        }
        return rows.filter { !$0.items.isEmpty }
    }

    func recentlyAddedHub(in library: MediaLibrary) async throws -> MediaHub? {
        let kind = try shelf(library)
        let newest = try await listing(XtreamCatalog.Query(kind: kind), page: Page(offset: 0, limit: Self.rowLength)).items
        return row(String(localized: "Recently Added"), kind, category: nil, newest)
    }

    private func row(_ title: String, _ kind: XtreamShelf.Kind, category: String?, _ items: [MediaItem]) -> MediaHub {
        let id = category.map { "\(kind.rawValue).category.\($0)" } ?? "\(kind.rawValue).recentlyAdded"
        return MediaHub(id: id, providerID: self.id, title: title, style: .shelf, items: items,
                        pagingKey: "\(kind.rawValue)|\(category ?? "")")
    }

    func hubPage(_ hub: MediaHub, page: Page) async throws -> PagedResult<MediaItem> {
        let key = (hub.pagingKey ?? "").split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard key.count == 2, let kind = XtreamShelf.Kind(rawValue: key[0]) else {
            return PagedResult(items: page.offset == 0 ? hub.items : [], total: hub.items.count, nextPage: nil)
        }
        return try await listing(XtreamCatalog.Query(kind: kind, category: key[1].isEmpty ? nil : key[1]), page: page)
    }

    func hubs() async throws -> [MediaHub] { [] }

    func continueWatching(limit: Int) async throws -> [MediaItem] {
        let state = watchStore.state
        try await prepare()
        return Array(await visible(state.continueWatching(id, .movie) + state.continueWatching(id, .episode)).prefix(limit))
    }

    func recentlyAdded(limit: Int) async throws -> [MediaItem] {
        try await listing(XtreamCatalog.Query(kind: .films), page: Page(offset: 0, limit: limit)).items
    }

    /// In what is already on the device: a search never waits for the lists to download.
    func search(_ query: String) async throws -> [MediaItem] {
        await hideLocked()
        return items(await catalog.search(query, .films, limit: Self.searchLimit), .films)
            + items(await catalog.search(query, .series, limit: Self.searchLimit), .series)
    }

    func related(for ref: MediaItemRef, kind: MediaKind) async throws -> RelatedContent {
        await hideLocked()
        let similar: [MediaItem] = switch XtreamItemID(ref.itemID) {
        case .film(let id): items(await catalog.similar(to: id, .films, limit: Self.rowLength), .films)
        case .show(let id), .season(let id, _), .episode(let id, _):
            items(await catalog.similar(to: id, .series, limit: Self.rowLength), .series)
        case nil: []
        }
        return RelatedContent(items: similar, collection: nil)
    }

    // MARK: Series

    private struct Show {
        let item: MediaItem
        let seasons: [MediaItem]
        /// In viewing order, specials last.
        let episodes: [MediaItem]
        let series: XtreamSeries
    }

    private func show(_ showID: String) async throws -> Show {
        try await prepare()
        let series = try await catalog.series(id: showID)
        let state = watchStore.state
        let bare = map.show(showID, series, listed: await catalog.title(.series, id: showID))
        let ordered = SeasonOrder.specialsLast(series.episodes) { $0.season }
        let episodes = ordered.map { state.applied(to: map.episode($0, of: bare, showID: showID)) }
        let seasons = SeasonOrder.specialsLast(series.seasons) { $0.number }.map { season in
            Self.counted(map.season(season, of: bare, showID: showID), episodes.filter { $0.seasonNumber == season.number })
        }
        return Show(item: Self.counted(bare, episodes), seasons: seasons, episodes: episodes, series: series)
    }

    /// A season or a show with how many of its `episodes` were watched.
    private static func counted(_ item: MediaItem, _ episodes: [MediaItem]) -> MediaItem {
        let played = episodes.count { $0.userState.isPlayed }
        return MediaItem(
            ref: item.ref, kind: item.kind, title: item.title, sortTitle: item.sortTitle, overview: item.overview, year: item.year,
            releaseDate: item.releaseDate, contentRating: item.contentRating, runtime: item.runtime, parentRef: item.parentRef,
            grandparentRef: item.grandparentRef, seriesTitle: item.seriesTitle, episodeNumber: nil, seasonNumber: item.seasonNumber,
            childProgress: ChildProgress(played: played, total: episodes.count),
            userState: MediaUserState(isPlayed: !episodes.isEmpty && played == episodes.count, viewOffset: 0, isFavorite: false,
                                      lastViewedAt: episodes.compactMap(\.userState.lastViewedAt).max()),
            artwork: item.artwork, parentArtwork: item.parentArtwork, grandparentArtwork: nil, genres: item.genres,
            externalIDs: item.externalIDs, libraryID: item.libraryID)
    }

    private func episodes(ofShow showID: String) async throws -> [MediaItem] { try await show(showID).episodes }

    func children(of itemRef: MediaItemRef) async throws -> [MediaItem] {
        switch XtreamItemID(itemRef.itemID) {
        case .show(let id): try await show(id).seasons
        case .season(let id, let number): try await episodes(ofShow: id).filter { $0.seasonNumber == number }
        default: []
        }
    }

    func allEpisodes(of showRef: MediaItemRef) async throws -> [MediaItem] {
        guard case .show(let id) = XtreamItemID(showRef.itemID) else { return [] }
        return try await episodes(ofShow: id)
    }

    /// A panel gives its pictures as they are: the device makes them small.
    func imageURL(_ url: URL, width: Int, height: Int) -> URL { ArtworkSizing.boxed(url, width: width, height: height) }

    // MARK: Details

    func fullDetail(for itemRef: MediaItemRef) async throws -> MediaItemDetail {
        switch XtreamItemID(itemRef.itemID) {
        case .film(let id): return try await filmDetail(id)
        case .show(let id):
            let show = try await show(id)
            return map.detail(show.item, about: show.series.about, sources: [], next: next(in: show))
        case .season(let id, let number):
            let show = try await show(id)
            guard let season = show.seasons.first(where: { $0.seasonNumber == number }) else { throw MediaProviderError.notFound }
            return map.detail(season, about: show.series.about, sources: [], next: nil)
        case .episode(let showID, let id):
            let show = try await show(showID)
            guard let item = show.episodes.first(where: { $0.ref == itemRef }),
                  let file = show.series.episodes.first(where: { $0.id == id })?.file else { throw MediaProviderError.notFound }
            return map.detail(item, about: show.series.about, sources: [map.source(file, id: id, url: nil)], next: nil)
        case nil: throw MediaProviderError.notFound
        }
    }

    /// Some panels answer nothing for some films: the list then tells what it knows.
    private func filmDetail(_ id: String) async throws -> MediaItemDetail {
        try await prepare()
        let title = await catalog.title(.films, id: id)
        let film: XtreamFilm?
        do { film = try await catalog.film(id: id) } catch {
            guard title != nil else { throw error }
            film = nil
        }
        let item = watchStore.state.applied(to: map.film(id, film, listed: title))
        return map.detail(item, about: film?.about, sources: [map.source(file(film, title), id: id, url: nil)], next: nil)
    }

    private func file(_ film: XtreamFilm?, _ title: XtreamTitle?) -> XtreamFile {
        var file = film?.file ?? XtreamFile()
        file.container = file.container ?? title?.container
        return file
    }

    /// The episode under way, else the first not watched yet.
    private func next(in show: Show) -> MediaItem? {
        let underWay = watchStore.state.continueWatching(id, .episode).first { $0.grandparentRef == show.item.ref }
        return show.episodes.first { $0.ref == underWay?.ref } ?? show.episodes.first { !$0.userState.isPlayed }
    }

    // MARK: Playback

    /// The file as it is, whatever the cap: a panel converts nothing.
    func resolveStream(for itemRef: MediaItemRef, sourceID: String?, maxBitrate: Int?) async throws -> StreamInfo {
        guard let source = try await fullDetail(for: itemRef).mediaSources.first else { throw MediaProviderError.notPlayable }
        let kind: XtreamShelf.Kind = itemRef.itemID.hasPrefix("movie:") ? .films : .series
        let file = XtreamFile(container: source.container, duration: source.duration, bitrate: source.bitrate,
                              videoCodec: source.videoTracks.first?.codec, width: source.videoTracks.first?.width,
                              height: source.videoTracks.first?.height)
        return StreamInfo(source: map.source(file, id: source.id, url: service.fileURL(kind, id: source.id, container: source.container)),
                          playSessionID: nil, trackInfoAvailable: false, headers: LiveTVClientIdentity.streamHeaders)
    }

    func progressReporter(for itemRef: MediaItemRef, sourceID: String?, playSessionID: String?) -> any ProgressReporter {
        XtreamProgressReporter(provider: self, ref: itemRef)
    }

    func setSelectedAudioTrack(_ trackID: String, source sourceID: String, of itemRef: MediaItemRef) async throws {}
    func setSelectedSubtitleTrack(_ trackID: String?, source sourceID: String, of itemRef: MediaItemRef) async throws {}

    // MARK: Downloads

    func canDownloadMedia() async -> Bool { true }

    /// The address holds the login, so it is made at each start and never kept with the download.
    func downloadSource(for itemRef: MediaItemRef, sourceID: String?) async throws -> DownloadSource {
        let stream = try await resolveStream(for: itemRef, sourceID: sourceID, maxBitrate: nil)
        guard let url = stream.source.streamURL else { throw MediaProviderError.notPlayable }
        return DownloadSource(url: url, headers: stream.headers)
    }

    // MARK: Watched

    func markPlayed(_ itemRef: MediaItemRef) async throws {
        let (items, following) = try await playable(itemRef)
        watchStore.change { $0.played(items, next: following, at: Date()) }
        try await followShow(of: itemRef)
    }

    func markUnplayed(_ itemRef: MediaItemRef) async throws {
        let (items, _) = try await playable(itemRef)
        watchStore.change { $0.unplayed(items) }
        try await followShow(of: itemRef)
    }

    func updateProgress(_ itemRef: MediaItemRef, position: TimeInterval) async throws {
        let item = try await fullDetail(for: itemRef).item
        // A player goes on reporting through the end credits of what it already finished.
        if let progress = WatchProgressPolicy.progress(offsetSeconds: position, runtimeSeconds: item.runtime),
           progress >= WatchProgressPolicy.completionThreshold {
            if !item.userState.isPlayed || item.userState.viewOffset > 0 { try await markPlayed(itemRef) }
            return
        }
        watchStore.change { $0.watched(item, to: position, of: item.runtime, at: Date()) }
    }

    func canRemoveFromContinueWatching(_ item: MediaItem) -> Bool { true }
    func removeFromContinueWatching(_ item: MediaItem) async throws { watchStore.change { $0.forgetCard(item) } }

    /// The films or episodes a mark is for, and the episode after them.
    private func playable(_ ref: MediaItemRef) async throws -> (items: [MediaItem], next: MediaItem?) {
        let (showID, isMarked): (String, (MediaItem) -> Bool)
        switch XtreamItemID(ref.itemID) {
        case .film: return ([try await fullDetail(for: ref).item], nil)
        case .show(let id): (showID, isMarked) = (id, { _ in true })
        case .season(let id, let number): (showID, isMarked) = (id, { $0.seasonNumber == number })
        case .episode(let id, _): (showID, isMarked) = (id, { $0.ref == ref })
        case nil: throw MediaProviderError.notFound
        }
        let episodes = try await episodes(ofShow: showID)
        let after = episodes.lastIndex(where: isMarked).map { episodes.index(after: $0) }
        return (episodes.filter(isMarked), after.flatMap { episodes.indices.contains($0) ? episodes[$0] : nil })
    }

    /// Lists only know the show: it is watched once every episode is.
    private func followShow(of ref: MediaItemRef) async throws {
        let showID: String
        switch XtreamItemID(ref.itemID) {
        case .show(let id), .season(let id, _), .episode(let id, _): showID = id
        default: return
        }
        let item = try await show(showID).item
        watchStore.change { state in
            state.entries[XtreamWatchState.key(item.ref)] = item.userState.isPlayed
                ? .init(isPlayed: true, viewedAt: item.userState.lastViewedAt) : nil
        }
    }

    // MARK: What a panel does not have

    func canRefreshMetadata() async -> Bool { false }
    func isOnWatchlist(_ ref: MediaItemRef) async -> Bool { false }
    func addToWatchlist(_ ref: MediaItemRef) async throws { throw MediaProviderError.backendSpecific(underlying: "watchlist not supported") }
    func removeFromWatchlist(_ ref: MediaItemRef) async throws { throw MediaProviderError.backendSpecific(underlying: "watchlist not supported") }
}

extension XtreamMediaProvider: AdultMarking {
    func adultMark(of itemRef: MediaItemRef) async -> AdultMark? {
        try? await prepare()
        let place: (folders: [ChannelFolder], isAdult: Bool)? = switch XtreamItemID(itemRef.itemID) {
        case .film(let id): await catalog.place(.films, id: id)
        case .show(let id), .season(let id, _), .episode(let id, _): await catalog.place(.series, id: id)
        case nil: nil
        }
        return place.map { place in
            AdultMark(folders: place.folders, isAdult: place.isAdult || place.folders.contains(where: adultLock.looksAdult))
        }
    }
}

/// Keeps the position on the device as the player reports it.
private struct XtreamProgressReporter: ProgressReporter {
    let provider: XtreamMediaProvider
    let ref: MediaItemRef

    func start(position: TimeInterval) async throws {}
    func progress(position: TimeInterval) async { try? await provider.updateProgress(ref, position: position) }
    func paused(at position: TimeInterval) async { await progress(position: position) }
    func stopped(at position: TimeInterval) async { await progress(position: position) }
}
