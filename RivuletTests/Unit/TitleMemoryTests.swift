// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class TitleMemoryTests: XCTestCase {
    private func ref(_ id: String) -> MediaItemRef { MediaItemRef(providerID: "emby:s", itemID: id) }

    private func page(_ id: String) -> TitleMemory.Page {
        let art = MediaArtwork(poster: nil, backdrop: nil, thumbnail: nil, logo: nil)
        let item = MediaItem(ref: ref(id), kind: .show, title: id, sortTitle: nil, overview: nil, year: nil, runtime: nil,
                             parentRef: nil, grandparentRef: nil, episodeNumber: nil, seasonNumber: nil, childProgress: nil,
                             userState: MediaUserState(isPlayed: false, viewOffset: 0, isFavorite: false, lastViewedAt: nil),
                             artwork: art, parentArtwork: nil, grandparentArtwork: nil)
        return .init(detail: MediaItemDetail(item: item, tagline: nil, genres: [], studios: [], cast: [], directors: [], writers: [],
                                             chapters: [], mediaSources: [], trailerURL: nil, contentRating: nil,
                                             nextEpisode: nil, collections: []))
    }

    func test_theOldestPageGoesFirst_andAPageSeenAgainIsNotTheOldest() {
        let memory = TitleMemory(limit: 2)
        for id in ["a", "b", "a", "c"] { memory.keep(page(id), for: ref(id), readIn: memory.generation) }
        XCTAssertEqual(memory.page(ref("a"))?.detail.item.title, "a")
        XCTAssertNil(memory.page(ref("b")))
        XCTAssertNotNil(memory.page(ref("c")))
    }

    /// A page left open through a profile change closes after it: what it held must not come back.
    func test_aPageReadBeforeForgetting_isNotKept() {
        let memory = TitleMemory()
        let before = memory.generation
        memory.keep(page("a"), for: ref("a"), readIn: before)
        memory.forget()
        XCTAssertNil(memory.page(ref("a")))
        memory.keep(page("a"), for: ref("a"), readIn: before)
        XCTAssertNil(memory.page(ref("a")))
    }
}
