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
        let catalog = LibraryCatalog(files: files)
        await sync(catalog, server, [movies])
        XCTAssertEqual(server.catalogRequests.map(\.page.offset), [0, 300, 600])
        let found = await catalog.search("movie649", providerOrder: ["emby:srv"]).titles
        XCTAssertEqual(found.first?.title, "Movie649")
        XCTAssertEqual(found.first?.libraryID, "1")
    }

    func test_nextLaunch_readsTheDisk_andAsksOnlyForCounts() async {
        let server = provider(["1": [Fixtures.entry("Dune")]])
        await sync(LibraryCatalog(files: files), server, [movies])

        let nextLaunch = provider(["1": [Fixtures.entry("Dune")]])
        let catalog = LibraryCatalog(files: files)
        await sync(catalog, nextLaunch, [movies])
        XCTAssertEqual(nextLaunch.catalogRequests.map(\.page), [Page(offset: 0, limit: 1)])
        let found = await titles("dune", in: catalog)
        XCTAssertEqual(found, ["Dune"])
    }

    func test_nextLaunch_downloadsAgainALibraryWhoseCountChanged() async {
        await sync(LibraryCatalog(files: files), provider(["1": [Fixtures.entry("Dune")], "2": [Fixtures.entry("Dark", kind: .show)]]),
                   [movies, shows])
        let nextLaunch = provider(["1": [Fixtures.entry("Dune"), Fixtures.entry("Dunkirk")], "2": [Fixtures.entry("Dark", kind: .show)]])
        let catalog = LibraryCatalog(files: files)
        await sync(catalog, nextLaunch, [movies, shows])
        let found = await titles("dun", in: catalog)
        XCTAssertEqual(Set(found), ["Dune", "Dunkirk"])
        XCTAssertEqual(nextLaunch.catalogRequests.filter { $0.libraryID == "2" }.count, 1)
    }

    func test_unreachableServer_keepsWhatTheDiskHolds() async {
        await sync(LibraryCatalog(files: files), provider(["1": [Fixtures.entry("Dune")]]), [movies])
        let catalog = LibraryCatalog(files: files)
        await sync(catalog, provider([:]), [movies])
        let found = await titles("dune", in: catalog)
        XCTAssertEqual(found, ["Dune"])
    }

    func test_signedOutServer_isLetGo() async {
        let catalog = LibraryCatalog(files: files)
        await sync(catalog, provider(["1": [Fixtures.entry("Dune")]]), [movies])
        catalog.sync(providers: [], libraries: [])
        await catalog.waitForSync()
        let found = await titles("dune", in: catalog)
        XCTAssertEqual(found, [])
    }

    func test_replace_showsTheNewWatchedMark() async {
        let catalog = LibraryCatalog(files: files)
        await sync(catalog, provider(["1": [Fixtures.entry("Dune")]]), [movies])
        catalog.replace(Fixtures.entry("Dune", played: true).item)
        let found = await catalog.search("dune", providerOrder: ["emby:srv"]).titles
        XCTAssertEqual(found.map(\.userState.isPlayed), [true])
        XCTAssertEqual(found.map(\.libraryID), ["1"])
    }

    func test_expiredFiles_areRemoved() throws {
        try files.save(CatalogSnapshot(), key: "old")
        files.removeExpired(now: .now)
        XCTAssertNotNil(files.load("old"))
        files.removeExpired(now: .now.addingTimeInterval(31 * 24 * 3600))
        XCTAssertNil(files.load("old"))
    }
}
