// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

final class CatalogIndexTests: XCTestCase {
    private typealias Fixtures = CatalogFixtures

    private func search(_ query: String, _ entries: [CatalogEntry]) -> SearchHits {
        CatalogIndex(entries).search(query, in: entries)
    }

    func test_titles_exactThenCastThenTypos() {
        let entries = [Fixtures.entry("Wicker Park", year: 2004),
                       Fixtures.entry("Elf", year: 2003, credits: [Fixtures.credit("Ann Wicked")]),
                       Fixtures.entry("Wicked", year: 2024)]
        XCTAssertEqual(search("wicked", entries).titles.map(\.title), ["Wicked", "Elf", "Wicker Park"])
    }

    func test_titles_equalMatchesAreNewestFirst() {
        let entries = [Fixtures.entry("Dune", year: 1984), Fixtures.entry("Dune", year: 2021, libraryID: "new")]
        XCTAssertEqual(search("dune", entries).titles.map(\.year), [2021, 1984])
    }

    func test_titles_shortQueryLeavesTheCastOut() {
        let entries = [Fixtures.entry("Heat", credits: [Fixtures.credit("Al Pacino")])]
        XCTAssertTrue(search("al", entries).isEmpty)
        XCTAssertEqual(search("pac", entries).titles.map(\.title), ["Heat"])
    }

    func test_people_mostTitlesFirst_withAnyPhotoFound() {
        let nolan = Fixtures.credit("Christopher Nolan", .writer)
        let entries = [Fixtures.entry("Westworld", credits: [Fixtures.credit("Jonathan Nolan", .writer)]),
                       Fixtures.entry("Tenet", credits: [nolan]),
                       Fixtures.entry("Inception", credits: [nolan, Fixtures.credit("Christopher Nolan", .director, photo: true)])]
        let people = search("nolan", entries).people
        XCTAssertEqual(people.map(\.name), ["Christopher Nolan", "Jonathan Nolan"])
        XCTAssertNotNil(people.first?.imageURL)
        XCTAssertEqual(people.first?.providerID, "emby:srv")
    }

    func test_genre_isAShelfNewestFirst() {
        let entries = [Fixtures.entry("Airplane!", year: 1980, genres: ["Comedy"]), Fixtures.entry("Barbie", year: 2023, genres: ["Comedy"]),
                       Fixtures.entry("Alien", year: 1979, genres: ["Horror"])]
        let shelves = search("comedy", entries).shelves
        XCTAssertEqual(shelves.map(\.name), ["Comedy"])
        XCTAssertEqual(shelves.first?.items.map(\.title), ["Barbie", "Airplane!"])
    }

    func test_merging_keepsPlacesTakesServerCopiesAndAddsTheRest() {
        func item(_ title: String, played: Bool = false) -> MediaItem { Fixtures.entry(title, played: played).item }
        let person = Fixtures.credit("Al Pacino", photo: true).person(providerID: "emby:srv")
        let device = SearchHits(titles: [item("Heat"), item("Heathers")], people: [person])
        let server = SearchHits(titles: [item("Heathers", played: true), item("Heatwave")],
                                people: [Fixtures.credit("Al Pacino").person(providerID: "emby:srv"),
                                         Fixtures.credit("Heath Ledger").person(providerID: "emby:srv")],
                                shelves: [SearchShelf(kind: .collection, name: "Heat", items: [item("Heat")])])
        let merged = device.merging(serverAnswer: server)
        XCTAssertEqual(merged.titles.map(\.title), ["Heat", "Heathers", "Heatwave"])
        XCTAssertEqual(merged.titles.map(\.userState.isPlayed), [false, true, false])
        XCTAssertEqual(merged.people.map(\.name), ["Al Pacino", "Heath Ledger"])
        XCTAssertNotNil(merged.people.first?.imageURL)
        XCTAssertEqual(merged.shelves.map(\.name), ["Heat"])
    }
}
