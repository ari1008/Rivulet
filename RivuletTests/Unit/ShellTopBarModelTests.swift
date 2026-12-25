// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class ShellTopBarModelTests: XCTestCase {
    private func items(_ tabs: SidebarTab...) -> [ShellTopBarItem] {
        ShellTopBarModel.items(from: [ShellSidebarSection(title: nil, items: tabs.map { ShellSidebarItem(tab: $0, title: "", icon: "") })])
    }

    func test_places_comeInTheirOwnOrder_eachOnce() {
        let bar = items(.account, .search, .home, .library(key: "1"), .library(key: "2"), .page(.channels), .page(.sport),
                        .liveTV(sourceId: nil), .settings)
        XCTAssertEqual(bar.map(\.kind), [.home, .liveTV, .sport, .library, .search])
        XCTAssertEqual(bar.map(\.tab), [.home, .liveTV(sourceId: nil), .page(.sport), .library(key: "1"), .search])
    }

    /// Hidden from the sidebar, hidden from the bar.
    func test_aPlaceTheSidebarDoesNotHave_isLeftOut() {
        XCTAssertEqual(items(.search, .home, .library(key: "1")).map(\.kind), [.home, .library, .search])
    }

    func test_oneSinglePlace_makesNoBar() {
        XCTAssertEqual(items(.account, .liveTV(sourceId: nil), .settings), [])
    }

    func test_theChannelsPage_neverStandsForLiveTV() {
        XCTAssertEqual(items(.home, .page(.channels), .search).map(\.kind), [.home, .search])
    }

    func test_theBar_showsOnThePagesItLeadsTo() {
        let bar = items(.search, .home, .library(key: "1"), .liveTV(sourceId: nil))
        XCTAssertTrue(ShellTopBarModel.shows(on: .home, items: bar))
        XCTAssertTrue(ShellTopBarModel.shows(on: .page(.channels), items: bar))
        XCTAssertTrue(ShellTopBarModel.shows(on: .providerLibrary(providerID: "a", libraryID: "b"), items: bar))
        XCTAssertFalse(ShellTopBarModel.shows(on: .search, items: bar))
        XCTAssertFalse(ShellTopBarModel.shows(on: .settings, items: bar))
        XCTAssertFalse(ShellTopBarModel.shows(on: .page(.sport), items: bar))
        XCTAssertFalse(ShellTopBarModel.shows(on: .home, items: []))
    }
}
