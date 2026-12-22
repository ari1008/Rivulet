// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class SmartCollectionsTests: XCTestCase {
    private typealias Fixtures = CatalogFixtures

    func test_platforms_holdTheirTitles_newestFirst_andSkipTheEmptyOnes() {
        let collections = SmartCollections([
            Fixtures.entry("Okja", year: 2017, studios: ["Netflix"]),
            Fixtures.entry("Roma", year: 2018, studios: ["Netflix"]),
            Fixtures.entry("Heat", year: 1995, studios: ["Warner Bros."])
        ])
        XCTAssertEqual(collections.platforms.map(\.title), ["Netflix"])
        XCTAssertEqual(collections.platforms.first?.items.map(\.title), ["Roma", "Okja"])
    }

    func test_genresAndDecades_needTwoTitles() {
        let collections = SmartCollections([
            Fixtures.entry("Heat", year: 1995, genres: ["Crime", "Drama"]),
            Fixtures.entry("Casino", year: 1995, genres: ["Crime"]),
            Fixtures.entry("Dune", year: 2021, genres: ["Science Fiction"])
        ])
        XCTAssertEqual(collections.genres.map(\.title), ["Crime"])
        XCTAssertEqual(collections.decades.map(\.kind), [.decade(1990)])
    }

    func test_people_areListedByJob_mostTitlesFirst() {
        let nolan = Fixtures.credit("Nolan", .director), mann = Fixtures.credit("Mann", .director)
        let collections = SmartCollections([
            Fixtures.entry("Heat", credits: [mann]),
            Fixtures.entry("Ali", credits: [mann]),
            Fixtures.entry("Tenet", credits: [nolan, Fixtures.credit("Nolan", .writer)]),
            Fixtures.entry("Dunkirk", credits: [nolan]),
            Fixtures.entry("Inception", credits: [nolan]),
            Fixtures.entry("Jaws", credits: [Fixtures.credit("Spielberg", .director)])
        ])
        XCTAssertEqual(collections.directors.map(\.person.name), ["Nolan", "Mann"])
        XCTAssertEqual(collections.directors.map(\.titleCount), [3, 2])
        XCTAssertTrue(collections.writers.isEmpty)
    }

    func test_actors_needThreeTitles() {
        let lead = Fixtures.credit("Lead"), extra = Fixtures.credit("Extra")
        let collections = SmartCollections([
            Fixtures.entry("One", credits: [lead, extra]),
            Fixtures.entry("Two", credits: [lead, extra]),
            Fixtures.entry("Three", credits: [lead])
        ])
        XCTAssertEqual(collections.actors.map(\.person.name), ["Lead"])
    }

    func test_people_takeAPhotoFromAnyOfTheirCredits() {
        let collections = SmartCollections([
            Fixtures.entry("One", credits: [Fixtures.credit("Nolan", .director)]),
            Fixtures.entry("Two", credits: [Fixtures.credit("Nolan", .director, photo: true)])
        ])
        XCTAssertNotNil(collections.directors.first?.person.imageURL)
    }

    func test_aTitleOnTwoServers_isListedOnce_fromTheFirst() {
        let collections = SmartCollections([
            Fixtures.entry("Roma", year: 2018, providerID: "emby:a", studios: ["Netflix"]),
            Fixtures.entry("Roma", year: 2018, providerID: "emby:b", studios: ["Netflix"])
        ])
        XCTAssertEqual(collections.platforms.first?.items.map(\.ref.providerID), ["emby:a"])
    }

    func test_catalog_leavesHiddenLibrariesOut() async {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = StubMediaProvider(id: "emby:srv", kind: .emby)
        server.catalogByLibrary = ["1": [Fixtures.entry("Roma", studios: ["Netflix"])],
                                   "2": [Fixtures.entry("Dark", kind: .show, studios: ["Netflix"])]]
        let catalog = LibraryCatalog(files: CatalogFiles(directory: directory))
        catalog.sync(providers: [server], libraries: [
            MediaLibrary(id: "1", providerID: "emby:srv", title: "Movies", kind: .movies),
            MediaLibrary(id: "2", providerID: "emby:srv", title: "TV", kind: .shows)
        ])
        XCTAssertTrue(catalog.isSyncing)
        await catalog.waitForSync()
        XCTAssertFalse(catalog.isSyncing)
        let shown = await catalog.smartCollections(providerOrder: ["emby:srv"], hiddenLibraries: ["emby:srv/2"])
        XCTAssertEqual(shown.collection(.platform(.netflix))?.items.map(\.title), ["Roma"])
    }
}
