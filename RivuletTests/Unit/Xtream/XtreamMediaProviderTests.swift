// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// A subscription's films and series behind `MediaProvider`, against a made-up panel.
@MainActor
final class XtreamMediaProviderTests: XCTestCase {
    private var directory: URL!
    private var defaults: UserDefaults!
    private var provider: XtreamMediaProvider!
    private var service: XtreamService!
    private let account = XtreamAccount(server: URL(string: "http://panel.test")!, username: "u", password: "p")
    private let suite = "XtreamMediaProviderTests"

    override func setUp() async throws {
        MockURLProtocol.reset()
        directory = .temporaryDirectory.appending(path: UUID().uuidString)
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        service = XtreamService(account: account,
                                session: URLSession(configuration: configuration))
        answer("get_vod_streams", """
        [{"stream_id":1,"name":"FR - Dune (2021)","rating":"7.8","added":"100","category_id":"3","container_extension":"mkv"},
         {"stream_id":2,"name":"Heat (1995)","rating":"8.2","added":"300","category_id":"4","container_extension":"mp4"},
         {"stream_id":3,"name":"Dune (1984)","rating":"6.2","added":"200","category_id":"3","container_extension":"mp4"}]
        """)
        answer("get_vod_categories", #"[{"category_id":"3","category_name":"Sci-Fi"},{"category_id":"4","category_name":"Crime"},{"category_id":"5","category_name":"Empty"}]"#)
        answer("get_series", #"[{"series_id":9,"name":"Dark","last_modified":"50","category_id":"8"}]"#)
        answer("get_series_categories", #"[{"category_id":"8","category_name":"Netflix"}]"#)
        answer("get_vod_info", id: ("vod_id", "1"), #"{"info":{"duration_secs":6000,"plot":"Sand."},"movie_data":{"container_extension":"mkv"}}"#)
        answer("get_series_info", id: ("series_id", "9"), """
        {"info":{"name":"Dark"},"episodes":{"1":[{"id":"11","episode_num":1,"season":1,"info":{"duration_secs":3000}},
         {"id":"12","episode_num":2,"season":1,"info":{"duration_secs":3000}}],"2":[{"id":"21","episode_num":1,"season":2}]}}
        """)
        provider = makeProvider()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        MockURLProtocol.reset()
    }

    private func makeProvider(adultLock: AdultLock? = nil) -> XtreamMediaProvider {
        XtreamMediaProvider(name: "test", sourceName: "Panel", service: service,
                            catalog: XtreamCatalog(service: service, name: "test", sourceID: "xtream", directory: directory),
                            watchStore: XtreamWatchStore(defaults: defaults), adultLock: adultLock ?? AdultLock(defaults: defaults, vault: .init(read: { nil }, write: { _ in true })))
    }

    private func answer(_ action: String, id: (String, String)? = nil, _ body: String) {
        let query = [URLQueryItem(name: "action", value: action)] + (id.map { [URLQueryItem(name: $0.0, value: $0.1)] } ?? [])
        let url = service.endpoint("player_api.php", query: query)
        MockURLProtocol.mockResponses[url] = (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    private func ref(_ id: XtreamItemID) -> MediaItemRef { MediaItemRef(providerID: provider.id, itemID: id.itemID) }
    private let page = Page(offset: 0, limit: 50)

    func test_libraries_rowsAndFolders() async throws {
        let libraries = try await provider.libraries()
        XCTAssertEqual(libraries.map(\.kind), [.movies, .shows])
        let rows = try await provider.hubs(in: libraries[0])
        XCTAssertEqual(rows.dropFirst().map(\.title), ["Sci-Fi", "Crime"], "an empty folder has no row")
        XCTAssertEqual(rows[0].items.map(\.title), ["Heat", "Dune", "FR - Dune"], "the newest first")
        let folder = try await provider.hubPage(rows[1], page: Page(offset: 1, limit: 1))
        XCTAssertEqual(folder.items.map(\.title), ["FR - Dune"])
    }

    func test_sortsAndFilters() async throws {
        let films = provider.library(.films)
        let byName = try await provider.items(in: films, sort: .titleAsc, page: page)
        XCTAssertEqual(byName.items.last?.title, "Heat")
        let byYear = try await provider.items(in: films, sort: .releaseDateAsc, page: page)
        XCTAssertEqual(byYear.items.map(\.year), [1984, 1995, 2021])
        var filter = LibraryFilter.none
        filter.decade = 1990
        let nineties = try await provider.items(in: films, sort: .titleAsc, filter: filter, page: page)
        XCTAssertEqual(nineties.items.map(\.title), ["Heat"])
    }

    func test_search_readsOnlyWhatTheDeviceHas() async throws {
        let before = try await provider.search("dune")
        XCTAssertTrue(before.isEmpty)
        XCTAssertTrue(MockURLProtocol.requestHistory.isEmpty)
        _ = try await provider.libraries()
        let after = try await provider.search("dune")
        XCTAssertEqual(Set(after.map(\.ref.itemID)), ["movie:1", "movie:3"])
    }

    func test_theCatalogIsReadFromDiskTheNextTime() async throws {
        _ = try await provider.libraries()
        MockURLProtocol.reset()
        let again = try await makeProvider().libraries()
        XCTAssertEqual(again.count, 2)
        XCTAssertTrue(MockURLProtocol.requestHistory.isEmpty)
    }

    func test_aFilm_playsAsItIsAndResumes() async throws {
        _ = try await provider.libraries()
        let stream = try await provider.resolveStream(for: ref(.film("1")), sourceID: nil, maxBitrate: 2000)
        XCTAssertEqual(stream.source.streamURL?.absoluteString, "http://panel.test/movie/u/p/1.mkv")
        XCTAssertEqual(stream.source.streamKind, .directPlay)
        XCTAssertTrue(provider.opensOneStream)

        try await provider.updateProgress(ref(.film("1")), position: 1500)
        var item = try await provider.fullDetail(for: ref(.film("1"))).item
        XCTAssertEqual(item.userState.viewOffset, 1500)
        var underWay = try await provider.continueWatching(limit: 10)
        XCTAssertEqual(underWay.map(\.ref.itemID), ["movie:1"])

        try await provider.updateProgress(ref(.film("1")), position: 5900)
        item = try await provider.fullDetail(for: ref(.film("1"))).item
        XCTAssertTrue(item.userState.isPlayed)
        XCTAssertEqual(item.userState.viewOffset, 0)
        underWay = try await provider.continueWatching(limit: 10)
        XCTAssertTrue(underWay.isEmpty)

        var filter = LibraryFilter.none
        filter.unwatchedOnly = true
        let left = try await provider.items(in: provider.library(.films), sort: .titleAsc, filter: filter, page: page)
        XCTAssertEqual(left.total, 2)
    }

    /// The panel says nothing of this film: its length is unknown, and the player marks it watched.
    func test_aFilmOfUnknownLength_staysWatchedThroughItsCredits() async throws {
        _ = try await provider.libraries()
        let heat = ref(.film("2"))
        try await provider.updateProgress(heat, position: 5000)
        var item = try await provider.fullDetail(for: heat).item
        XCTAssertEqual(item.userState.viewOffset, 5000)
        try await provider.markPlayed(heat)
        try await provider.updateProgress(heat, position: 6000)
        item = try await provider.fullDetail(for: heat).item
        XCTAssertTrue(item.userState.isPlayed)
        XCTAssertEqual(item.userState.viewOffset, 0)
    }

    func test_anEpisode_handsItsCardToTheNext() async throws {
        try await provider.updateProgress(ref(.episode(show: "9", id: "12")), position: 600)
        var underWay = try await provider.continueWatching(limit: 10)
        XCTAssertEqual(underWay.map(\.ref.itemID), ["episode:9:12"])
        try await provider.markPlayed(ref(.episode(show: "9", id: "12")))
        underWay = try await provider.continueWatching(limit: 10)
        XCTAssertEqual(underWay.map(\.ref.itemID), ["episode:9:21"])
        let detail = try await provider.fullDetail(for: ref(.show("9")))
        XCTAssertEqual(detail.nextEpisode?.ref.itemID, "episode:9:21")
        XCTAssertEqual(detail.item.childProgress?.played, 1)
    }

    func test_markingAShow_marksEveryEpisode() async throws {
        try await provider.markPlayed(ref(.show("9")))
        let seasons = try await provider.children(of: ref(.show("9")))
        XCTAssertEqual(seasons.map(\.userState.isPlayed), [true, true])
        let shows = try await provider.items(in: provider.library(.series), sort: .titleAsc, page: page)
        XCTAssertEqual(shows.items.first?.userState.isPlayed, true)
        try await provider.markUnplayed(ref(.season(show: "9", number: 2)))
        let show = try await provider.fullDetail(for: ref(.show("9"))).item
        XCTAssertFalse(show.userState.isPlayed)
    }

    // MARK: Adult lock

    func test_pornographyIsNowhereUntilTheCodeIsTyped() async throws {
        answer("get_vod_streams", """
        [{"stream_id":1,"name":"Dune","added":"100","category_id":"3"},
         {"stream_id":2,"name":"Dune naked","added":"300","category_id":"4"},
         {"stream_id":3,"name":"Dune bare","added":"200","category_id":"3","is_adult":"1"},
         {"stream_id":4,"name":"Dune slasher 18+","added":"50","category_id":"5"},
         {"stream_id":5,"name":"Arrival","added":"40","category_id":"3"}]
        """)
        answer("get_vod_categories", #"[{"category_id":"3","category_name":"Sci-Fi"},{"category_id":"4","category_name":"XXX"},{"category_id":"5","category_name":"Horror 18+"}]"#)
        var code: String?
        let lock = AdultLock(defaults: defaults, vault: .init(read: { code }, write: { code = $0; return true }), isActive: true)
        provider = makeProvider(adultLock: lock)
        let films = provider.library(.films)

        let rows = try await provider.hubs(in: films)
        XCTAssertEqual(rows.map(\.title).dropFirst(), ["Sci-Fi", "Horror 18+"])
        var listed = try await provider.items(in: films, sort: .titleAsc, page: page)
        XCTAssertEqual(listed.total, 3)
        let genres = try await provider.filterOptions(in: films).genres
        XCTAssertEqual(genres.map(\.name), ["Sci-Fi", "Horror 18+"])
        var found = try await provider.search("dune")
        XCTAssertEqual(Set(found.map(\.ref.itemID)), ["movie:1", "movie:4"], "an age rating hides nothing")
        let shuffled = try await provider.shuffledItems(in: films, unwatchedOnly: false, limit: 10)
        XCTAssertEqual(shuffled.count, 3)

        try await provider.updateProgress(ref(.film("2")), position: 600)
        var underWay = try await provider.continueWatching(limit: 10)
        XCTAssertTrue(underWay.isEmpty)

        XCTAssertTrue(lock.create(code: "1234"))
        found = try await provider.search("dune")
        XCTAssertEqual(found.count, 4)
        listed = try await provider.items(in: films, sort: .titleAsc, page: page)
        XCTAssertEqual(listed.total, 5)
        underWay = try await provider.continueWatching(limit: 10)
        XCTAssertEqual(underWay.count, 1)

        lock.lockAgain()
        found = try await provider.search("dune")
        XCTAssertEqual(found.count, 2)
    }

    // MARK: Downloads

    func test_downloadIsTheFileItselfAndItsPlaceIsKnown() async throws {
        answer("get_vod_streams", #"[{"stream_id":1,"name":"Dune","category_id":"3","container_extension":"mkv"},{"stream_id":2,"name":"Bare","category_id":"4"}]"#)
        answer("get_vod_categories", #"[{"category_id":"3","category_name":"Sci-Fi"},{"category_id":"4","category_name":"XXX"}]"#)
        let source = try await provider.downloadSource(for: ref(.film("1")), sourceID: nil)
        XCTAssertEqual(source.request.url?.absoluteString, "http://panel.test/movie/u/p/1.mkv")
        let plain = await provider.adultMark(of: ref(.film("1")))
        XCTAssertEqual(plain?.isAdult, false)
        XCTAssertEqual(plain?.folders.map(\.title), ["Sci-Fi"])
        let adult = await provider.adultMark(of: ref(.film("2")))
        XCTAssertEqual(adult?.isAdult, true)
        let unknown = await provider.adultMark(of: ref(.film("99")))
        XCTAssertNil(unknown)
    }

    /// A launch needs two numbers: they come without the titles, and are counted again when the lock says otherwise.
    func test_theCountsAreKeptWithoutTheTitles() async throws {
        answer("get_vod_streams", """
        [{"stream_id":1,"name":"Dune","added":"100","category_id":"3"},{"stream_id":2,"name":"Dune naked","added":"300","category_id":"4"}]
        """)
        answer("get_vod_categories", #"[{"category_id":"3","category_name":"Sci-Fi"},{"category_id":"4","category_name":"XXX"}]"#)
        var code: String?
        func lock() -> AdultLock {
            AdultLock(defaults: defaults, vault: .init(read: { code }, write: { code = $0; return true }), isActive: true)
        }
        let counted = try await makeProvider(adultLock: lock()).summary()
        XCTAssertEqual([counted.films, counted.series], [1, 1])

        // The next launch, the lists themselves out of reach.
        MockURLProtocol.reset()
        func move(from: String, to: String) throws {
            for kind in ["films", "series"] {
                try FileManager.default.moveItem(at: directory.appending(path: "\(from)-\(kind)"), to: directory.appending(path: "\(to)-\(kind)"))
            }
        }
        try move(from: "test", to: "aside")
        let nextLock = lock()
        let known = try await makeProvider(adultLock: nextLock).summary()
        XCTAssertEqual([known.films, known.series], [1, 1])
        XCTAssertTrue(nextLock.shield.hides([ChannelFolder(sourceId: "xtream", title: "XXX")], isAdult: false), "locked before any title is read")
        XCTAssertTrue(MockURLProtocol.requestHistory.isEmpty)

        // A search is the first to read them, behind the lock.
        try move(from: "aside", to: "test")
        provider = makeProvider(adultLock: nextLock)
        _ = try await provider.summary()
        let found = try await provider.search("dune")
        XCTAssertEqual(found.map(\.ref.itemID), ["movie:1"])

        XCTAssertTrue(nextLock.create(code: "1234"))
        let open = try await provider.summary()
        XCTAssertEqual(open.films, 2)
        let relocked = try await makeProvider(adultLock: lock()).summary()
        XCTAssertEqual(relocked.films, 1, "the open count is not the one kept")
        XCTAssertTrue(MockURLProtocol.requestHistory.isEmpty)
    }

    // MARK: Show or hide

    func test_hidden_nothingIsRegisteredOrDownloaded() async throws {
        let registry = MediaProviderRegistry.shared
        let provider = try XCTUnwrap(provider)
        defaults.set(false, forKey: IPTVLibraries.shownKey)
        let iptv = IPTVLibraries(defaults: defaults, registry: registry) { _ in provider }
        iptv.use([.init(id: "xtream:test", name: "Panel", account: account)])
        await Task.yield()
        XCTAssertTrue(iptv.hasSubscriptions)
        XCTAssertNil(registry.provider(for: provider.id))
        XCTAssertTrue(MockURLProtocol.requestHistory.isEmpty)

        iptv.isShown = true
        XCTAssertNotNil(registry.provider(for: provider.id))
        for _ in 0..<200 where iptv.libraries.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(iptv.libraries.count, 2)
        XCTAssertEqual(iptv.statuses[provider.id], .ready(films: 3, series: 1))

        iptv.isShown = false
        XCTAssertTrue(iptv.libraries.isEmpty)
        XCTAssertNil(registry.provider(for: provider.id))
    }
}
