// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class LibraryCatalogTests: XCTestCase {
    private typealias Fixtures = CatalogFixtures
    private let movies = MediaLibrary(id: "1", providerID: "emby:srv", title: "Movies", kind: .movies)
    private let shows = MediaLibrary(id: "2", providerID: "emby:srv", title: "TV", kind: .shows)
    private var directory: URL!
    private var files: CatalogFiles { CatalogFiles(directory: directory) }

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func provider(_ catalog: [String: [CatalogEntry]]) -> StubMediaProvider {
        let provider = StubMediaProvider(id: "emby:srv", kind: .emby)
        provider.catalogByLibrary = catalog
        return provider
    }

    private func sync(_ catalog: LibraryCatalog, _ provider: StubMediaProvider, _ libraries: [MediaLibrary]) async {
        catalog.sync(providers: [provider], libraries: libraries)
        await catalog.waitForSync()
    }

    private func titles(_ query: String, in catalog: LibraryCatalog) async -> [String] {
        await catalog.search(query, providerOrder: ["emby:srv"]).titles.map(\.title)
    }

    func test_sync_downloadsEveryPage_andNamesTheLibrary() async {
        let server = provider(["1": (0..<650).map { Fixtures.entry("Movie\($0)") }])
        let catalog = LibraryCatalog(files: files, retryDelay: .zero, checkpointInterval: .zero)
        await sync(catalog, server, [movies])
        XCTAssertEqual(server.catalogRequests.map(\.page.offset), [0, 300, 600])
        let found = await catalog.search("movie649", providerOrder: ["emby:srv"]).titles
        XCTAssertEqual(found.first?.title, "Movie649")
        XCTAssertEqual(found.first?.libraryID, "1")
    }

    func test_aLibrarysTitles_inOrder_fromTheDiskAlone() async {
        let old = Fixtures.entry("Zodiac", year: 2007), recent = Fixtures.entry("Dune", year: 2021)
        await sync(LibraryCatalog(files: files, retryDelay: .zero, checkpointInterval: .zero), provider(["1": [old, recent], "2": [Fixtures.entry("Dark", kind: .show)]]), [movies, shows])

        let server = provider([:]), catalog = LibraryCatalog(files: files)
        let byDate = await catalog.titles(in: movies, of: server, sort: .releaseDateDesc, limit: 10)
        XCTAssertEqual(byDate?.map(\.title), ["Dune", "Zodiac"])
        let series = await catalog.titles(in: shows, of: server, sort: .titleAsc, limit: 10)
        XCTAssertEqual(series?.map(\.title), ["Dark"])
        XCTAssertTrue(server.catalogRequests.isEmpty)
        let unknown = await catalog.titles(in: MediaLibrary(id: "3", providerID: "emby:srv", title: "New", kind: .movies), of: server, sort: .titleAsc, limit: 10)
        XCTAssertNil(unknown)
    }

    func test_theDownloadWaitsForTheViewer() async {
        let server = provider(["1": (0..<650).map { Fixtures.entry("Movie\($0)") }])
        let catalog = LibraryCatalog(files: files, retryDelay: .zero, checkpointInterval: .zero)
        catalog.holdDownload()
        catalog.sync(providers: [server], libraries: [movies])
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(server.catalogRequests.isEmpty)
        catalog.resumeDownload()
        await catalog.waitForSync()
        XCTAssertEqual(server.catalogRequests.count, 3)
    }

    func test_nextLaunch_readsTheDisk_andAsksOnlyForCounts() async {
        let server = provider(["1": [Fixtures.entry("Dune")]])
        await sync(LibraryCatalog(files: files, retryDelay: .zero, checkpointInterval: .zero), server, [movies])

        let nextLaunch = provider(["1": [Fixtures.entry("Dune")]])
        let catalog = LibraryCatalog(files: files, retryDelay: .zero, checkpointInterval: .zero)
        await sync(catalog, nextLaunch, [movies])
        XCTAssertEqual(nextLaunch.catalogRequests.map(\.page), [Page(offset: 0, limit: 1)])
        let found = await titles("dune", in: catalog)
        XCTAssertEqual(found, ["Dune"])
    }

    func test_nextLaunch_downloadsAgainALibraryWhoseCountChanged() async {
        await sync(LibraryCatalog(files: files, retryDelay: .zero, checkpointInterval: .zero), provider(["1": [Fixtures.entry("Dune")], "2": [Fixtures.entry("Dark", kind: .show)]]),
                   [movies, shows])
        let nextLaunch = provider(["1": [Fixtures.entry("Dune"), Fixtures.entry("Dunkirk")], "2": [Fixtures.entry("Dark", kind: .show)]])
        let catalog = LibraryCatalog(files: files, retryDelay: .zero, checkpointInterval: .zero)
        await sync(catalog, nextLaunch, [movies, shows])
        let found = await titles("dun", in: catalog)
        XCTAssertEqual(Set(found), ["Dune", "Dunkirk"])
        XCTAssertEqual(nextLaunch.catalogRequests.filter { $0.libraryID == "2" }.count, 1)
    }

    func test_unreachableServer_keepsWhatTheDiskHolds() async {
        await sync(LibraryCatalog(files: files, retryDelay: .zero, checkpointInterval: .zero), provider(["1": [Fixtures.entry("Dune")]]), [movies])
        let catalog = LibraryCatalog(files: files, retryDelay: .zero, checkpointInterval: .zero)
        await sync(catalog, provider([:]), [movies])
        let found = await titles("dune", in: catalog)
        XCTAssertEqual(found, ["Dune"])
    }

    private func movies(_ count: Int) -> [CatalogEntry] { (0..<count).map { Fixtures.entry("Movie\($0)") } }

    func test_slowServer_isAskedForShorterPages() async {
        let server = provider(["1": movies(250)])
        server.catalogLimit = 100
        let catalog = LibraryCatalog(files: files, retryDelay: .zero)
        await sync(catalog, server, [movies])
        XCTAssertEqual(server.catalogRequests.map(\.page.limit), [300, 100, 100, 100])
        XCTAssertTrue(catalog.unfinished.isEmpty)
        let found = await titles("movie249", in: catalog)
        XCTAssertEqual(found.first, "Movie249")
    }

    func test_interruptedDownload_goesOnAtTheNextLaunch() async {
        let failing = provider(["1": movies(900)])
        failing.catalogReach = 600
        let first = LibraryCatalog(files: files, retryDelay: .zero)
        await sync(first, failing, [movies])
        XCTAssertEqual(first.unfinished, ["emby:srv"])
        XCTAssertNil(first.progress)
        let partial = await titles("movie599", in: first)
        XCTAssertEqual(partial.first, "Movie599", "what was read is searchable")

        let answering = provider(["1": movies(900)])
        let nextLaunch = LibraryCatalog(files: files, retryDelay: .zero)
        await sync(nextLaunch, answering, [movies])
        XCTAssertEqual(answering.catalogRequests.map(\.page.offset), [600])
        XCTAssertTrue(nextLaunch.unfinished.isEmpty)
        let found = await titles("movie899", in: nextLaunch)
        XCTAssertEqual(found.first, "Movie899")
    }

    func test_failedRefresh_keepsTheWholeLibrary() async {
        await sync(LibraryCatalog(files: files), provider(["1": movies(700)]), [movies])
        let failing = provider(["1": movies(701)])
        failing.catalogReach = 300
        let catalog = LibraryCatalog(files: files, retryDelay: .zero)
        await sync(catalog, failing, [movies])
        let found = await titles("movie699", in: catalog)
        XCTAssertEqual(found.first, "Movie699")
        XCTAssertEqual(catalog.unfinished, ["emby:srv"])
    }

    func test_signedOutServer_isLetGo() async {
        let catalog = LibraryCatalog(files: files, retryDelay: .zero, checkpointInterval: .zero)
        await sync(catalog, provider(["1": [Fixtures.entry("Dune")]]), [movies])
        catalog.sync(providers: [], libraries: [])
        await catalog.waitForSync()
        let found = await titles("dune", in: catalog)
        XCTAssertEqual(found, [])
    }

    func test_replace_showsTheNewWatchedMark() async {
        let catalog = LibraryCatalog(files: files, retryDelay: .zero, checkpointInterval: .zero)
        await sync(catalog, provider(["1": [Fixtures.entry("Dune")]]), [movies])
        catalog.replace(Fixtures.entry("Dune", played: true).item)
        let found = await catalog.search("dune", providerOrder: ["emby:srv"]).titles
        XCTAssertEqual(found.map(\.userState.isPlayed), [true])
        XCTAssertEqual(found.map(\.libraryID), ["1"])
    }

    /// More titles than a part holds, in two libraries, one of them unfinished.
    func test_file_givesBackWhatWasSaved() throws {
        var full = CatalogSnapshot.Library(id: "1", total: 1_201, fetchedAt: .now)
        full.entries = (0..<1_201).map { Fixtures.entry("Movie\($0)", credits: [Fixtures.credit("Zendaya", photo: true)]) }
        let partial = CatalogSnapshot.Library(id: "2", total: 9, fetchedAt: .now, entries: [Fixtures.entry("Dark", kind: .show)], nextOffset: 1)
        try files.save(CatalogSnapshot(libraries: [full, partial]), key: "server")
        let read = try XCTUnwrap(files.load("server"))
        XCTAssertEqual(read.libraries.map(\.id), ["1", "2"])
        XCTAssertEqual(read.libraries.map(\.isComplete), [true, false])
        XCTAssertEqual(read.entries.map(\.item), full.entries.map(\.item) + partial.entries.map(\.item))
        XCTAssertEqual(read.entries[1_200].credits, full.entries[1_200].credits)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 1, "no leftover")
    }

    func test_expiredFiles_areRemoved() throws {
        try files.save(CatalogSnapshot(), key: "old")
        files.removeExpired(now: .now)
        XCTAssertNotNil(files.load("old"))
        files.removeExpired(now: .now.addingTimeInterval(31 * 24 * 3600))
        XCTAssertNil(files.load("old"))
    }
}
