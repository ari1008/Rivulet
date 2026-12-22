// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// Collections by studio, country, award and mood.
@MainActor
final class MoreCollectionsTests: XCTestCase {
    private typealias Fixtures = CatalogFixtures

    func test_studiosAndCountries_needTwoTitles_mostFirst() {
        let collections = SmartCollections([
            Fixtures.entry("Up", studios: ["Pixar"], countries: ["US"]),
            Fixtures.entry("Coco", studios: ["Pixar", "Walt Disney Pictures"], countries: ["US"]),
            Fixtures.entry("Cars", studios: ["Pixar"], countries: ["US"]),
            Fixtures.entry("Ponyo", studios: ["Studio Ghibli"], countries: ["JP"]),
            Fixtures.entry("Porco Rosso", studios: ["Studio Ghibli"], countries: ["JP"])
        ])
        XCTAssertEqual(collections.studios.map(\.title), ["Pixar", "Studio Ghibli"])
        XCTAssertEqual(collections.countries.map(\.kind), [.country("US"), .country("JP")])
        XCTAssertEqual(collections.collection(.studio("Studio Ghibli"))?.items.count, 2)
    }

    func test_countryName_readsEveryServersSpelling() {
        for name in ["United States of America", "United States", "USA", "États-Unis", "us"] {
            XCTAssertEqual(CountryName.code(name), "US", name)
        }
        for name in ["France", "Frankreich"] { XCTAssertEqual(CountryName.code(name), "FR", name) }
        XCTAssertEqual(CountryName.code("South Korea"), "KR")
        XCTAssertEqual(CountryName.code("United Kingdom"), "GB")
        XCTAssertNil(CountryName.code("Soviet Union"))
        XCTAssertNil(CountryName.code("ZZ"))
    }

    func test_awards_matchFilmsByEitherId_neverShows() throws {
        let winners = try FilmAwards(json: Data(#"{"oscar":{"imdb":["tt1"],"tmdb":["7"]},"cannes":{"imdb":[],"tmdb":["7"]}}"#.utf8))
        let collections = SmartCollections([
            Fixtures.entry("Film", tmdb: "7"),
            Fixtures.entry("Show with the same number", kind: .show, tmdb: "7"),
            Fixtures.entry("Loser", tmdb: "8"),
            Fixtures.entry("No id")
        ], awards: winners)
        XCTAssertEqual(collections.awards.map(\.kind), [.award(.oscar), .award(.cannes)])
        XCTAssertEqual(collections.collection(.award(.oscar))?.items.map(\.title), ["Film"])
    }

    /// The file shipped with the app: Anatomy of a Fall won all three, Heat none.
    func test_bundledAwards_knowTheirWinners() {
        func won(_ tmdb: String) -> [FilmAward] {
            FilmAward.allCases.filter { FilmAwards.bundled.won($0, Fixtures.entry("Film", tmdb: tmdb).item) }
        }
        XCTAssertEqual(won("915935"), [.oscar, .cesar, .cannes])
        XCTAssertEqual(won("949"), [])
    }

    func test_moods_followTheGenres_inEveryKnownLanguage() {
        func moods(_ genres: String...) -> [Mood] {
            let known = Mood.Genre.named(genres)
            return Mood.allCases.filter { $0.suits(known) }
        }
        XCTAssertEqual(moods("Comedy"), [.laugh])
        XCTAssertEqual(moods("Comédie"), [.laugh])
        XCTAssertEqual(moods("Komödie"), [.laugh])
        XCTAssertEqual(moods("Comedy", "Horror"), [.thrill])
        XCTAssertEqual(moods("Drame", "Romance"), [.romance, .cry])
        XCTAssertEqual(moods("Crime", "Drama"), [])
        XCTAssertEqual(moods("Action & Adventure", "Kids"), [.family, .action, .escape])
        XCTAssertEqual(moods("Science-Fiction & Fantastique"), [.escape])
        XCTAssertEqual(moods("Documentary"), [.learn])
        XCTAssertEqual(moods("Unknown"), [])
    }

    func test_moodCollections_needTwoTitles() {
        let collections = SmartCollections([
            Fixtures.entry("One", genres: ["Comedy"]), Fixtures.entry("Two", genres: ["Comedy"]),
            Fixtures.entry("Three", genres: ["Horror"])
        ])
        XCTAssertEqual(collections.moods.map(\.kind), [.mood(.laugh)])
    }

    func test_covers_differWhileTheTitlesLast() {
        let collections = SmartCollections([
            Fixtures.entry("New", year: 2024, genres: ["Comedy"], studios: ["A24"], backdrop: true),
            Fixtures.entry("Old", year: 2022, genres: ["Comedy"], studios: ["A24"], backdrop: true)
        ])
        // The page's order: mood, studio, genre, decade.
        let covers = [collections.moods, collections.studios, collections.genres, collections.decades].map { $0.first?.cover?.title }
        XCTAssertEqual(covers, ["New", "Old", "New", "Old"])
    }

    func test_cover_prefersWideArt_thenAPoster_thenNone() {
        func cover(_ entries: CatalogEntry...) -> String? { SmartCollections(entries).genres.first?.cover?.title }
        let bare = Fixtures.entry("Bare", year: 2024, genres: ["Drama"])
        let poster = Fixtures.entry("Poster", year: 2023, genres: ["Drama"], poster: true)
        let wide = Fixtures.entry("Wide", year: 2022, genres: ["Drama"], poster: true, backdrop: true)
        XCTAssertEqual(cover(bare, poster, wide), "Wide")
        XCTAssertEqual(cover(bare, poster), "Poster")
        XCTAssertNil(cover(bare, Fixtures.entry("Bare too", genres: ["Drama"])))
    }
}
