// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Synchronization
import XCTest
@testable import Rivulet

@MainActor
final class MergedTitlesTests: XCTestCase {
    private struct Down: Error, Equatable {}

    private func title(_ name: String, on server: String = "a", added: TimeInterval? = nil, year: Int? = nil,
                       ids: [String: String]? = nil, kind: MediaKind = .movie) -> MediaItem {
        MediaItem(ref: MediaItemRef(providerID: server, itemID: name), kind: kind, title: name, sortTitle: nil, overview: nil, year: year,
                  runtime: nil, parentRef: nil, grandparentRef: nil, episodeNumber: nil, seasonNumber: nil, childProgress: nil,
                  userState: MediaUserState(isPlayed: false, viewOffset: 0, isFavorite: false, lastViewedAt: nil),
                  artwork: MediaArtwork(poster: nil, backdrop: nil, thumbnail: nil, logo: nil), parentArtwork: nil, grandparentArtwork: nil,
                  externalIDs: ids, addedAt: added.map(Date.init(timeIntervalSince1970:)))
    }

    private func library(_ titles: [MediaItem]) -> MergedTitles.Load {
        { page in
            let items = Array(titles.dropFirst(page.offset).prefix(page.limit))
            return PagedResult(items: items, total: titles.count, nextPage: nil)
        }
    }

    func test_newestFirstAcrossLibrariesAndPages() async throws {
        let plex = library([9, 7, 5, 3, 1].map { title("p\($0)", added: TimeInterval($0)) })
        let emby = library([8, 6, 2].map { title("e\($0)", on: "b", added: TimeInterval($0)) })
        let merged = MergedTitles([plex, emby], sort: .addedAtDesc, pageSize: 2)
        let first = try await merged.next(4).map(\.title), rest = try await merged.next(10).map(\.title), end = try await merged.next(10)
        XCTAssertEqual(first, ["p9", "e8", "p7", "e6"])
        XCTAssertEqual(rest, ["p5", "p3", "e2", "p1"])
        XCTAssertTrue(end.isEmpty)
    }

    /// An optimized build once gave every answer to the first library, and asked the others for ever: the asking stops
    /// here, so that it fails instead.
    func test_eachLibraryIsAskedOncePerPage() async throws {
        let asked = Mutex(0)
        let libraries = (0..<4).map { number -> MergedTitles.Load in
            let load = library((0..<30).map { title("\(number)-\($0)", added: TimeInterval(1000 - $0 * 4 - number)) })
            return { page in
                let count = asked.withLock { $0 += 1; return $0 }
                guard count <= 40 else { throw Down() }
                return try await load(page)
            }
        }
        let shown = try await MergedTitles(libraries, sort: .addedAtDesc, pageSize: 20).next(60)
        XCTAssertEqual(shown.count, 60)
        XCTAssertEqual(shown.prefix(5).map(\.title), ["0-0", "1-0", "2-0", "3-0", "0-1"])
        XCTAssertEqual(asked.withLock { $0 }, 4)
    }

    func test_oneCopyOfATitleOnTwoServers() async throws {
        let ids = ["tmdb": "12"]
        let merged = MergedTitles([library([title("Film", added: 5, ids: ids)]),
                                   library([title("Film", on: "b", added: 4, ids: ids), title("Film", on: "b2", added: 3, ids: ids, kind: .show)])],
                                  sort: .addedAtDesc)
        let shown = try await merged.next(10)
        // The same number is another title as a series.
        XCTAssertEqual(shown.map(\.ref.providerID), ["a", "b2"])
    }

    func test_byTitleLeavesOutTheArticle() {
        XCTAssertTrue(MergedTitles.precedes(title("The Aviary"), title("Bridge"), sort: .titleAsc))
        XCTAssertFalse(MergedTitles.precedes(title("Theory"), title("Bridge"), sort: .titleAsc))
        XCTAssertTrue(MergedTitles.precedes(title("New", year: 2024), title("Old", year: 1999), sort: .releaseDateDesc))
    }

    func test_aLibraryThatFailsLeavesTheOthers() async throws {
        let merged = MergedTitles([{ _ in throw Down() }, library([title("Film", added: 1)])], sort: .addedAtDesc)
        let shown = try await merged.next(10), failures = await merged.failures.count
        XCTAssertEqual(shown.map(\.title), ["Film"])
        XCTAssertEqual(failures, 1)
    }

    func test_throwsWhenNoLibraryAnswers() async {
        let merged = MergedTitles([{ _ in throw Down() }], sort: .addedAtDesc)
        do {
            _ = try await merged.next(10)
            XCTFail("should throw")
        } catch { XCTAssertTrue(error is Down) }
    }

    func test_nothingWithNoLibrary() async throws {
        let shown = try await MergedTitles([], sort: .titleAsc).next(10)
        XCTAssertTrue(shown.isEmpty)
    }
}
