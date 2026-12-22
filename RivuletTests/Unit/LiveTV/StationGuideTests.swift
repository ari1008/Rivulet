// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class StationGuideTests: XCTestCase {
    private let noon = Date(timeIntervalSince1970: 1_705_320_000)  // 2024-01-15 12:00 UTC

    private func guide() async throws -> StationGuide {
        let xml = """
        <tv><channel id="TF1.fr"><display-name>TF1</display-name></channel>
        <channel id="off.fr"><display-name>Off</display-name></channel>
        <programme start="20240115120000 +0000" stop="20240115130000 +0000" channel="TF1.fr"><title>Journal</title><icon src="http://pics.invalid/1.jpg"/></programme>
        <programme start="20240116120000 +0000" stop="20240116130000 +0000" channel="TF1.fr"><title>Demain</title></programme></tv>
        """
        let result = try await XMLTVParser().parse(data: Data(xml.utf8))
        return StationGuide(result, candidates: ["hd": ["TF1.fr"], "4k": ["TF1.fr"], "off": ["off.fr"], "other": ["M6.fr"]])
    }

    func test_everyChannelOfAStationShowsItUnderItsOwnId() async throws {
        let listings = try await guide().listings(for: ["hd", "4k", "off", "other"], from: noon, to: noon.addingTimeInterval(3600))
        XCTAssertEqual(listings.keys.sorted(), ["4k", "hd"])
        XCTAssertEqual(listings["4k"]?.map(\.title), ["Journal"])
        XCTAssertEqual(listings["4k"]?.first?.id, "4k:1705320000")
        XCTAssertEqual(listings["hd"]?.first?.id, "hd:1705320000")
        XCTAssertEqual(listings["4k"]?.first?.iconURL, URL(string: "http://pics.invalid/1.jpg"))
        XCTAssertEqual(listings["4k"]?.first?.detailsID, listings["hd"]?.first?.detailsID)
    }

    func test_onlyTheHoursAskedForAreListed() async throws {
        let guide = try await guide()
        let tomorrow = noon.addingTimeInterval(86_400)
        XCTAssertEqual(guide.listings(for: ["hd"], from: tomorrow, to: tomorrow.addingTimeInterval(60))["hd"]?.map(\.title), ["Demain"])
        XCTAssertTrue(guide.listings(for: ["hd"], from: noon.addingTimeInterval(7200), to: noon.addingTimeInterval(9000)).isEmpty)
        XCTAssertTrue(guide.covers("hd"))
        XCTAssertFalse(guide.covers("off"))
    }

    func test_aMovedAiringLeavesTheSourcesOwnIdBehind() {
        let airing = UnifiedProgram(id: "a", channelId: "one", title: "Film", startTime: noon, endTime: noon.addingTimeInterval(60),
                                    sourceGuid: "plex://episode/1", year: 1999)
        let moved = airing.moved(to: "two")
        XCTAssertNil(moved.sourceGuid)
        XCTAssertEqual(moved.year, 1999)
        XCTAssertEqual(airing.sourceGuid, "plex://episode/1")
    }
}
