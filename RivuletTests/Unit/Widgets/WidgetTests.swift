// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class WidgetTests: XCTestCase {
    private func item(_ id: String, kind: MediaKind = .movie, show: String? = nil, offset: TimeInterval = 0,
                      played: Bool = false, provider: String = "jellyfin:a") -> MediaItem {
        let art = { (name: String) in
            MediaArtwork(poster: URL(string: "http://server/\(name).jpg?token=secret"), backdrop: nil, thumbnail: nil, logo: nil)
        }
        return MediaItem(ref: MediaItemRef(providerID: provider, itemID: id), kind: kind, title: id, sortTitle: nil, overview: nil,
                         year: 1995, runtime: 100, parentRef: nil,
                         grandparentRef: show.map { MediaItemRef(providerID: provider, itemID: $0) }, seriesTitle: show,
                         episodeNumber: show == nil ? nil : 2, seasonNumber: show == nil ? nil : 1, childProgress: nil,
                         userState: MediaUserState(isPlayed: played, viewOffset: offset, isFavorite: false, lastViewedAt: nil),
                         artwork: art(id), parentArtwork: nil, grandparentArtwork: show.map(art))
    }

    private func hub(_ id: String, _ items: [MediaItem]) -> MediaHub {
        MediaHub(id: id, providerID: "jellyfin:a", title: id, style: .shelf, items: items)
    }

    func test_toWatch_startsWithWhatWasStartedOncePerShow() {
        let picks = WidgetTitles.toWatch(
            continueWatching: [item("e2", kind: .episode, show: "Dark", offset: 40), item("e3", kind: .episode, show: "Dark")],
            watchlist: [item("Heat"), item("Seen", played: true)])
        XCTAssertEqual(picks.map(\.title.name), ["Dark", "Heat"])
        XCTAssertEqual(picks[0].title.progress ?? 0, 0.4, accuracy: 0.001)
        XCTAssertEqual(picks[0].posterURL?.lastPathComponent, "Dark.jpg")
        XCTAssertEqual(picks[1].title.detail, "1995")
    }

    func test_arrivals_takeTurnsBetweenLibraries() {
        let picks = WidgetTitles.arrivals([
            hub("1.recentlyAdded", [item("A1"), item("A2"), item("A3")]), hub("top", [item("X")]), hub("2.recentlyAdded", [item("B1")])
        ])
        XCTAssertEqual(picks.map(\.title.name), ["A1", "B1", "A2", "A3"])
    }

    func test_title_opensOnItsServerAndKeepsTheTokenOut() throws {
        let title = try XCTUnwrap(WidgetTitles.arrivals([hub("1.recentlyAdded", [item("Heat")])]).first?.title)
        let link = try XCTUnwrap(title.link.flatMap(RivuletLink.init))
        XCTAssertEqual(link, RivuletLink(.detail, ratingKey: "Heat", server: "jellyfin:a"))
        XCTAssertFalse(String(data: try JSONEncoder().encode(title), encoding: .utf8)?.contains("secret") ?? true)
    }

    func test_store_keepsOnlyThePostersInUse() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = WidgetStore(folder: folder)
        XCTAssertEqual(store.read(), WidgetSnapshot())
        try store.writePoster(Data([1]), name: "old.jpg")
        try store.writePoster(Data([2]), name: "new.jpg")
        let snapshot = WidgetSnapshot(toWatch: [.init(id: "1", name: "Heat", detail: nil, link: nil, progress: nil, poster: "new.jpg")])
        try store.write(snapshot)
        XCTAssertEqual(store.read(), snapshot)
        XCTAssertTrue(store.hasPoster("new.jpg"))
        XCTAssertFalse(store.hasPoster("old.jpg"))
    }
}
