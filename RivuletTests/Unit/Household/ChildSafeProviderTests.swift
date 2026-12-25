// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class ChildSafeProviderTests: XCTestCase {
    private func item(_ id: String, _ rating: String? = nil, kind: MediaKind = .movie, show: String? = nil) -> MediaItem {
        MediaItem(ref: MediaItemRef(providerID: "emby:a", itemID: id), kind: kind, title: id, sortTitle: nil, overview: nil, year: nil,
                  contentRating: rating, runtime: nil, parentRef: nil,
                  grandparentRef: show.map { MediaItemRef(providerID: "emby:a", itemID: $0) },
                  episodeNumber: nil, seasonNumber: nil, childProgress: nil,
                  userState: MediaUserState(isPlayed: false, viewOffset: 0, isFavorite: false, lastViewedAt: nil),
                  artwork: MediaArtwork(poster: nil, backdrop: nil, thumbnail: nil, logo: nil), parentArtwork: nil, grandparentArtwork: nil)
    }

    nonisolated private static func detail(_ item: MediaItem) -> MediaItemDetail {
        MediaItemDetail(item: item, tagline: nil, genres: [], studios: [], cast: [], directors: [], writers: [], chapters: [],
                        mediaSources: [], trailerURL: nil, contentRating: item.contentRating, nextEpisode: nil, collections: [])
    }

    // MARK: Ratings

    func test_ratingsOfManyCountries() {
        for (rating, age) in ["G": 0, "PG": 8, "PG-13": 13, "R": 17, "TV-MA": 17, "TV-Y7": 7, "TV-14": 14, "FR-12": 12, "fr/Tous publics": 0,
                              "Tous publics": 0, "TP": 0, "12": 12, "-16": 16, "12A": 12, "FSK 16": 16, "de/6": 6, "GB-PG": 8, "18+": 18, "M/12": 12] {
            XCTAssertEqual(AgeRating.age(of: rating), age, rating)
        }
        for rating in [nil, "", "NR", "Unrated", "Not Rated", "A", "Approved"] { XCTAssertNil(AgeRating.age(of: rating), rating ?? "nil") }
        XCTAssertTrue(AgeRating.suits("PG", age: 8))
        XCTAssertFalse(AgeRating.suits("PG-13", age: 12))
        XCTAssertFalse(AgeRating.suits(nil, age: 16), "a title nobody rated stays out")
    }

    // MARK: Lists

    func test_onlyWhatSuitsTheAge() async throws {
        let base = StubMediaProvider(id: "emby:a", kind: .emby)
        base.continueWatchingItems = [item("mild", "PG"), item("hard", "R"), item("unrated")]
        base.searchItems = [item("hard", "FR-18"), item("mild", "FR-U")]
        let child = ChildSafeProvider(base, age: 10)
        let resumed = try await child.continueWatching(limit: 10), found = try await child.search("x")
        XCTAssertEqual(resumed.map(\.ref.itemID), ["mild"])
        XCTAssertEqual(found.map(\.ref.itemID), ["mild"])
    }

    func test_anEpisodeFollowsItsShow() async throws {
        let shows = ["adult": item("adult", "TV-MA", kind: .show), "kids": item("kids", "TV-Y", kind: .show)]
        let base = StubMediaProvider(id: "emby:a", kind: .emby)
        base.detailResultFor = { ref in Self.detail(try XCTUnwrap(shows[ref.itemID])) }
        base.continueWatchingItems = [item("e1", "TV-G", kind: .episode, show: "adult"), item("e2", kind: .episode, show: "kids"),
                                      item("e3", kind: .episode, show: "kids")]
        let resumed = try await ChildSafeProvider(base, age: 8).continueWatching(limit: 10)
        XCTAssertEqual(resumed.map(\.ref.itemID), ["e2", "e3"])
        XCTAssertEqual(base.playbackCalls.filter { $0 == "detail(kids)" }.count, 1, "asked once")
    }

    func test_pagesAreThoseOfWhatShows() async throws {
        let base = StubMediaProvider(id: "emby:a", kind: .emby)
        let library = MediaLibrary(id: "m", providerID: "emby:a", title: "Movies", kind: .movies)
        base.libraryList = [library, MediaLibrary(id: "mu", providerID: "emby:a", title: "Music", kind: .music)]
        base.itemsByLibrary["m"] = (0..<10).map { item("\($0)", $0.isMultiple(of: 2) ? "G" : "R") }
        let child = ChildSafeProvider(base, age: 8)
        let first = try await child.items(in: library, sort: .titleAsc, page: Page(offset: 0, limit: 3))
        XCTAssertEqual(first.items.map(\.ref.itemID), ["0", "2", "4"])
        XCTAssertEqual(first.total, 5)
        let last = try await child.items(in: library, sort: .titleAsc, page: try XCTUnwrap(first.nextPage))
        XCTAssertEqual(last.items.map(\.ref.itemID), ["6", "8"])
        XCTAssertNil(last.nextPage)
        XCTAssertEqual(base.itemsRequests.count, 1)
        let libraries = try await child.libraries()
        XCTAssertEqual(libraries.map(\.id), ["m"])
    }

    func test_nothingElsePlaysWhateverLedToIt() async throws {
        let base = StubMediaProvider(id: "emby:a", kind: .emby)
        base.detailResult = Self.detail(item("hard", "R"))
        let child = ChildSafeProvider(base, age: 12)
        do {
            _ = try await child.resolveStream(for: item("hard").ref, sourceID: nil, maxBitrate: nil)
            XCTFail("played")
        } catch {}
        XCTAssertFalse(base.playbackCalls.contains { $0.hasPrefix("stream") })
    }

    // MARK: Registry

    func test_theRegistryGivesAChildTheSafeOnes() {
        let registry = MediaProviderRegistry()
        var age: Int? = 10
        registry.childAge = { age }
        let emby = StubMediaProvider(id: "emby:a", kind: .emby)
        registry.register(emby)
        registry.register(StubMediaProvider(id: "iptv:a", kind: .iptv))
        XCTAssertTrue(registry.provider(for: "emby:a") is ChildSafeProvider)
        XCTAssertTrue(registry.provider(for: "emby:a") as AnyObject === registry.provider(for: "emby:a") as AnyObject)
        XCTAssertNil(registry.provider(for: "iptv:a"))
        XCTAssertEqual(registry.enabledProviders().map(\.id), ["emby:a"])
        age = nil
        XCTAssertTrue(registry.provider(for: "emby:a") as AnyObject === emby)
        XCTAssertNotNil(registry.provider(for: "iptv:a"))
    }
}
