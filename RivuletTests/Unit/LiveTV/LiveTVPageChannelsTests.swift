// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

final class LiveTVPageChannelsTests: XCTestCase {
    private func channels(_ ids: [String]) -> [UnifiedChannel] {
        ids.map { UnifiedChannel(id: $0, sourceType: .xtream, sourceId: "s", name: $0) }
    }

    func test_theSectionsChannelsComeEndToEnd() {
        let sections = [ChannelSection(title: "A", channels: channels(["1", "2"])), ChannelSection(title: "B", channels: channels(["3"]))]
        XCTAssertEqual(LiveTVPage.channels(of: sections).map(\.id), ["1", "2", "3"])
        XCTAssertEqual(LiveTVPage.channels(of: Array(sections.prefix(1))).map(\.id), ["1", "2"])
        XCTAssertTrue(LiveTVPage.channels(of: []).isEmpty)
    }
}
