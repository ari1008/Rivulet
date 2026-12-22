// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Synchronization
import XCTest
@testable import Rivulet

@MainActor
final class StreamingGuideTests: XCTestCase {
    private typealias Title = StreamingGuide.Title
    private var file: URL!
    private let roma = Title(type: .movie, id: 426426)
    private let dark = Title(type: .tv, id: 70523)

    override func setUp() async throws {
        file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: file)
    }

    /// A guide answering `answers`, and the titles it was asked for.
    private func guide(_ answers: [Title: Set<StreamingPlatform>]) -> (guide: StreamingGuide, asked: AskedTitles) {
        let asked = AskedTitles()
        let guide = StreamingGuide(file: file) { title in
            asked.add(title)
            guard let platforms = answers[title] else { throw URLError(.badServerResponse) }
            return platforms
        }
        return (guide, asked)
    }

    func test_reply_keepsSubscriptionsAndAds_inTheRegion() throws {
        let reply = Data("""
        {"id":1,"results":{
          "FR":{"link":"x","flatrate":[{"provider_id":8,"provider_name":"Netflix"},{"provider_name":"HBO Max Amazon Channel"}],
                "ads":[{"provider_name":"Amazon Prime Video with Ads"}],
                "buy":[{"provider_name":"Apple TV"}],"rent":[{"provider_name":"Canal+"}]},
          "US":{"flatrate":[{"provider_name":"Hulu"}]}}}
        """.utf8)
        XCTAssertEqual(try StreamingGuide.platforms(in: reply, region: "FR"), [.netflix, .hboMax, .primeVideo])
        XCTAssertEqual(try StreamingGuide.platforms(in: reply, region: "BE"), [])
    }

    func test_title_needsATMDBIdAndAMovieOrShow() {
        func title(_ kind: MediaKind, tmdb: String?) -> Title? { Title(CatalogFixtures.entry("Title", kind: kind, tmdb: tmdb).item) }
        XCTAssertEqual(title(.movie, tmdb: "426426"), roma)
        XCTAssertEqual(title(.show, tmdb: "70523"), dark)
        XCTAssertNil(title(.movie, tmdb: nil))
        XCTAssertNil(title(.episode, tmdb: "1"))
    }

    func test_update_asksOnce_andTheNextLaunchReadsTheDisk() async {
        let first = guide([roma: [.netflix], dark: []])
        var changes = 0
        first.guide.update([roma, dark, roma]) { changes += 1 }
        await first.guide.waitForUpdate()
        XCTAssertEqual(first.asked.titles.count, 2)
        XCTAssertEqual(changes, 1)

        let nextLaunch = guide([:])
        nextLaunch.guide.update([roma, dark]) {}
        await nextLaunch.guide.waitForUpdate()
        XCTAssertEqual(nextLaunch.asked.titles, [])
        let known = await nextLaunch.guide.platforms()
        XCTAssertEqual(known, [roma.key: [.netflix], dark.key: []])
    }

    func test_update_stopsWhenMostRequestsFail_andLeavesThoseTitlesUnknown() async {
        let offline = guide([:])
        offline.guide.update((0..<250).map { Title(type: .movie, id: $0) }) { XCTFail("nothing changed") }
        await offline.guide.waitForUpdate()
        XCTAssertEqual(offline.asked.titles.count, 100, "one batch")
        let known = await offline.guide.platforms()
        XCTAssertTrue(known.isEmpty)
    }

    /// Made by Netflix but streaming elsewhere, and the other way round; a title the guide does
    /// not know falls back on its studio.
    func test_collections_followTheGuide_thenTheStudio() {
        let collections = SmartCollections([
            CatalogFixtures.entry("Heat", studios: ["Warner Bros."], tmdb: "1"),
            CatalogFixtures.entry("Moved", studios: ["Netflix"], tmdb: "2"),
            CatalogFixtures.entry("Unknown", studios: ["Netflix"])
        ], streaming: ["movie/1": [.netflix], "movie/2": [.primeVideo]])
        XCTAssertEqual(collections.collection(.platform(.netflix))?.items.map(\.title), ["Heat", "Unknown"])
        XCTAssertEqual(collections.collection(.platform(.primeVideo))?.items.map(\.title), ["Moved"])
    }
}

private final class AskedTitles: Sendable {
    private let stored = Mutex<[StreamingGuide.Title]>([])
    var titles: [StreamingGuide.Title] { stored.withLock { $0 } }
    func add(_ title: StreamingGuide.Title) { stored.withLock { $0.append(title) } }
}
