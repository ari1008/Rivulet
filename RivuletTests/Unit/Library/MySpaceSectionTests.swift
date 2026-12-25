// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class MySpaceSectionTests: XCTestCase {
    func test_downloadsAndLibrariesAreAlwaysThere() {
        XCTAssertEqual(MySpaceSection.sections(.init()), [.downloads, .libraries])
    }

    func test_everythingInOrder() {
        let all = MySpaceSection.Offer(kinds: [.movies, .shows], hasWatchlist: true, hasFavorites: true, hasLiveTV: true,
                                       hasCollections: true, hasRequests: true)
        XCTAssertEqual(MySpaceSection.sections(all), MySpaceSection.allCases)
        XCTAssertEqual(MySpaceSection.sections(.init(kinds: [.shows], hasLiveTV: true)), [.series, .recordings, .downloads, .libraries])
    }

    func test_originNamesEachKindOfServerOnce() {
        XCTAssertEqual(TitleOrigin.servers.title(servers: [.plex, .plex]), "Plex")
        XCTAssertEqual(TitleOrigin.servers.title(servers: [.plex, .emby, .plex]), ["Plex", "Emby"].formatted(.list(type: .and)))
        XCTAssertEqual(TitleOrigin.iptv.title(servers: [.plex]), MediaProviderKind.iptv.displayName)
    }
}
