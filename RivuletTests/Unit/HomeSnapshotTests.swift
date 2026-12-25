// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import CryptoKit
import XCTest
@testable import Rivulet

/// Home kept for the next launch: what is shown again, to whom, and what is left on the device.
final class HomeSnapshotTests: XCTestCase {
    private func item(_ id: String, _ provider: String) -> MediaItem { JellyfinFixtures.mediaItem(id, providerID: provider) }

    private func rows(_ provider: String) -> HomeFeed.ServerRows {
        HomeFeed.ServerRows(
            libraries: [MediaLibrary(id: "1", providerID: provider, title: "Films", kind: .movies)],
            continueWatching: [item("cw", provider)],
            rowsByLibrary: ["1": [MediaHub(id: "\(provider)|recent", providerID: provider, title: "Recent", style: .shelf,
                                           items: [item("film", provider)])]])
    }

    private func snapshot(owner: String = "me") -> HomeSnapshot {
        HomeSnapshot(owner: owner,
                     servers: ["emby:a": .init(account: "emby:a|u1", rows: rows("emby:a")),
                               "plex:b": .init(account: "plex:b|token", rows: rows("plex:b"))],
                     personalRows: [PersonalRow(id: "f", providerID: "plex:b", title: "Favorites", identifier: "f", items: [item("fav", "plex:b")])],
                     trending: [item("hot", "emby:a"), item("hit", "plex:b")])
    }

    func test_theSameServersAndPersonSeeAllOfIt() throws {
        let shown = try XCTUnwrap(snapshot().shown(to: "me", accounts: ["emby:a": "emby:a|u1", "plex:b": "plex:b|token"]))
        XCTAssertEqual(Set(shown.servers.keys), ["emby:a", "plex:b"])
        XCTAssertEqual(shown.trending.count, 2)
        XCTAssertEqual(shown.personalRows.count, 1)
    }

    func test_anotherPersonSeesNothing() {
        XCTAssertNil(snapshot().shown(to: "someone", accounts: ["emby:a": "emby:a|u1", "plex:b": "plex:b|token"]))
    }

    func test_aServerSignedOutOrUnderAnotherUserLeavesNothing() throws {
        let one = try XCTUnwrap(snapshot().shown(to: "me", accounts: ["emby:a": "emby:a|u1"]))
        XCTAssertEqual(Array(one.servers.keys), ["emby:a"])
        XCTAssertEqual(one.trending.map(\.ref.providerID), ["emby:a"])
        XCTAssertTrue(one.personalRows.isEmpty)

        let other = try XCTUnwrap(snapshot().shown(to: "me", accounts: ["emby:a": "emby:a|u2", "plex:b": "plex:b|token"]))
        XCTAssertEqual(Array(other.servers.keys), ["plex:b"])
        XCTAssertNil(snapshot().shown(to: "me", accounts: [:]))
    }

    func test_theFileIsReadBackIsNotInClearAndIsCleared() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let key = SymmetricKey(size: .bits256)
        let store = HomeSnapshotStore(directory: directory, key: { key })
        await store.save(snapshot())

        let read = await store.load()
        XCTAssertEqual(read?.servers["emby:a"]?.rows, rows("emby:a"))
        let file = try Data(contentsOf: directory.appending(path: "home"))
        XCTAssertNil(file.range(of: Data("token".utf8)))
        XCTAssertNil(file.range(of: Data("Films".utf8)))
        let stranger = await HomeSnapshotStore(directory: directory, key: { SymmetricKey(size: .bits256) }).load()
        XCTAssertNil(stranger)

        await store.clear()
        let cleared = await store.load()
        XCTAssertNil(cleared)
    }

    @MainActor
    func test_savedRowsShowUntilTheServerAnswersAndStandIfItCannot() async throws {
        let server = StubMediaProvider(id: "emby:a", kind: .emby)
        server.libraryList = [MediaLibrary(id: "1", providerID: "emby:a", title: "Films", kind: .movies)]
        server.continueWatchingItems = [item("newer", "emby:a")]
        let loader = HomeFeedLoader()
        var homes: [HomeFeed.Assembled] = []
        loader.onChange = { homes.append($0) }

        loader.restore(["emby:a": rows("emby:a")], selectedID: nil, secondaryIDs: ["emby:a"])
        XCTAssertEqual(homes.last?.continueWatching.first?.map(\.ref.itemID), ["cw"])
        XCTAssertEqual(homes.last?.shelves.count, 1)

        try await loader.load(selected: nil, secondary: [server])
        XCTAssertEqual(homes.last?.continueWatching.first?.map(\.ref.itemID), ["newer"])

        loader.restore(["emby:a": rows("emby:a")], selectedID: nil, secondaryIDs: ["emby:a"])
        server.librariesError = MediaProviderError.unreachable
        try await loader.load(selected: nil, secondary: [server])
        XCTAssertEqual(homes.last?.continueWatching.first?.map(\.ref.itemID), ["cw"], "old rows stand")
        XCTAssertEqual(homes.last?.failures.keys.sorted(), ["emby:a"], "and the failure is told")
    }

    @MainActor
    func test_trendingStandsWhenItCannotBeAskedAgain() async {
        let server = StubMediaProvider(id: "emby:a", kind: .emby)
        let sources = HomeHeroSources()
        sources.trendingTitles = { [] }
        sources.restore(trending: [item("hot", "emby:a")], servers: ["emby:a"])
        sources.expire()
        let kept = await sources.trending(providers: [server])
        XCTAssertEqual(kept.map(\.ref.itemID), ["hot"])
        sources.reset()
        let none = await sources.trending(providers: [server])
        XCTAssertTrue(none.isEmpty)
    }
}
