// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class MergedTitlesTests: XCTestCase {
    private func title(_ name: String, on server: String = "a", added: TimeInterval? = nil, year: Int? = nil,
                       ids: [String: String]? = nil, kind: MediaKind = .movie) -> MediaItem {
        MediaItem(ref: MediaItemRef(providerID: server, itemID: name), kind: kind, title: name, sortTitle: nil, overview: nil, year: year,
                  runtime: nil, parentRef: nil, grandparentRef: nil, episodeNumber: nil, seasonNumber: nil, childProgress: nil,
                  userState: MediaUserState(isPlayed: false, viewOffset: 0, isFavorite: false, lastViewedAt: nil),
                  artwork: MediaArtwork(poster: nil, backdrop: nil, thumbnail: nil, logo: nil), parentArtwork: nil, grandparentArtwork: nil,
                  externalIDs: ids, addedAt: added.map(Date.init(timeIntervalSince1970:)))
    }

    private func names(_ listings: [MergedTitles.Listing], limit: Int = 60) -> [String] {
        MergedTitles.page(listings, sort: .addedAtDesc, limit: limit).titles.map(\.title)
    }

    private func added(_ days: [Int], _ prefix: String = "") -> [MediaItem] {
        days.map { title("\(prefix)\($0)", added: TimeInterval($0)) }
    }

    func test_newestFirstAcrossLibraries() {
        let plex = MergedTitles.Listing(confirmed: added([9, 7, 5], "p"), isFinished: true), emby = MergedTitles.Listing(confirmed: added([8, 6], "e"))
        XCTAssertEqual(names([plex, emby], limit: 3), ["p9", "e8", "p7"])
        XCTAssertEqual(MergedTitles.page([plex, emby], sort: .addedAtDesc, limit: 3).unsure, [])
        // The list goes past what Emby said: it has to say more.
        XCTAssertEqual(MergedTitles.page([plex, emby], sort: .addedAtDesc, limit: 5).unsure, [1])
    }

    func test_keptTitlesFollowTheConfirmedOnes() {
        let listing = MergedTitles.Listing(confirmed: added([9, 6]), kept: added([8, 7, 6, 5, 4]))
        // 8 and 7 are gone from the server, which lists 6 right after 9.
        XCTAssertEqual(names([listing]), ["9", "6", "5", "4"])
    }

    func test_theListWaitsWhereALibraryAnsweringRunsOut() {
        var short = MergedTitles.Listing(confirmed: added([9, 8], "a"), isAnswering: true)
        let long = MergedTitles.Listing(confirmed: added([7, 5, 3], "b"), isFinished: true)
        XCTAssertEqual(names([short, long]), ["a9", "a8"])
        short.isAnswering = false
        XCTAssertEqual(names([short, long]), ["a9", "a8", "b7", "b5", "b3"])
    }

    func test_oneCopyOfATitleOnTwoServers() {
        let ids = ["tmdb": "12"]
        let shown = MergedTitles.page([
            MergedTitles.Listing(confirmed: [title("Film", added: 5, ids: ids)]),
            MergedTitles.Listing(confirmed: [title("Film", on: "b", added: 4, ids: ids), title("Film", on: "b2", added: 3, ids: ids, kind: .show)])
        ], sort: .addedAtDesc, limit: 10).titles
        // The same number is another title as a series.
        XCTAssertEqual(shown.map(\.ref.providerID), ["a", "b2"])
    }

    func test_byTitleLeavesOutTheArticle() {
        XCTAssertTrue(MergedTitles.precedes(title("The Aviary"), title("Bridge"), sort: .titleAsc))
        XCTAssertFalse(MergedTitles.precedes(title("Theory"), title("Bridge"), sort: .titleAsc))
        XCTAssertTrue(MergedTitles.precedes(title("New", year: 2024), title("Old", year: 1999), sort: .releaseDateDesc))
    }
}
