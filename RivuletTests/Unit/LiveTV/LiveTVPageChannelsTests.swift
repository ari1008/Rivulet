// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

final class LiveTVPageChannelsTests: XCTestCase {
    private func channels(_ ids: [String]) -> [UnifiedChannel] {
        ids.map { UnifiedChannel(id: $0, sourceType: .xtream, sourceId: "s", name: $0) }
    }

    func test_theSectionsChannelsComeEndToEnd() {
        let sections = [["1", "2"], ["3"]].map { ChannelSection(scope: .list(id: $0[0]), title: $0[0], stations: channels($0).map(Station.init)) }
        let page = LiveTVPageModel.Page(scope: .mine, sections: sections)
        XCTAssertEqual(page.channels.map(\.id), ["1", "2", "3"])
        XCTAssertEqual(page.headings, [0: "1", 2: "3"])
        XCTAssertEqual(LiveTVPage.channels(of: sections).map(\.id), ["1", "2", "3"])
        XCTAssertEqual(LiveTVPage.channels(of: Array(sections.prefix(1))).map(\.id), ["1", "2"])
        XCTAssertTrue(LiveTVPage.channels(of: []).isEmpty)
    }
}
