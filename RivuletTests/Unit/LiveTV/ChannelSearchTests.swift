// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

final class ChannelSearchTests: XCTestCase {
    private let sections = [
        ChannelSection(scope: .mine, title: "Mine", stations: [station("Télé Une", 1), station("Arena", 12)]),
        ChannelSection(scope: .allChannels, title: "All", stations: [station("Plaza", 120), station("Tele Deux", 2)]),
    ]

    func testFindsANameWhateverItsAccentsAndCase() async {
        let found = await ChannelSearch.sections(sections, matching: "tele")
        XCTAssertEqual(found.map { $0.stations.map(\.name) }, [["Télé Une"], ["Tele Deux"]])
    }

    func testFindsTheFirstDigitsOfANumberAndDropsEmptySections() async {
        let found = await ChannelSearch.sections(sections, matching: "12")
        XCTAssertEqual(found.map { $0.stations.map(\.name) }, [["Arena"], ["Plaza"]])
        let none = await ChannelSearch.sections(sections, matching: "zzz")
        XCTAssertEqual(none, [])
    }
}

private func station(_ name: String, _ number: Int) -> Station {
    Station(UnifiedChannel(id: name, sourceType: .xtream, sourceId: "a", channelNumber: ChannelNumber(major: number), name: name))
}
