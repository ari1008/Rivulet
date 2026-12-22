// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class ChannelArchiveTests: XCTestCase {
    /// 2026-12-22 20:45 UTC.
    private let start = Date(timeIntervalSince1970: 1_797_972_300)
    private var end: Date { start.addingTimeInterval(7200) }
    private let live = URL(string: "http://host:8080/live/user/p%2Fss/42.ts")!

    func test_xtreamAsksInThePanelsOwnTime() {
        let archive = ChannelArchive(days: 3, style: .xtream(timeZone: "Europe/Paris"))
        XCTAssertEqual(archive.url(live: live, from: start, to: end)?.absoluteString,
                       "http://host:8080/timeshift/user/p%2Fss/120/2026-12-22:21-45/42.ts")
    }

    func test_playlistTemplates() {
        let template = ChannelArchive(catchup: "default", days: "7", source: "http://host/a?s=${start}&d={duration}")
        XCTAssertEqual(template?.url(live: live, from: start, to: end)?.absoluteString, "http://host/a?s=1797972300&d=7200")
        let shift = ChannelArchive(catchup: "shift", days: "7", source: nil)
        XCTAssertEqual(shift?.url(live: URL(string: "http://host/a.ts?t=1")!, from: start, to: end, now: end)?.absoluteString,
                       "http://host/a.ts?t=1&utc=1797972300&lutc=1797979500")
        XCTAssertNil(ChannelArchive(catchup: nil, days: "7", source: nil))
        XCTAssertNil(ChannelArchive(catchup: "default", days: "7", source: nil))
    }

    func test_onlyThePastItKeeps() {
        let archive = ChannelArchive(days: 2, style: .xtream(timeZone: nil))
        XCTAssertTrue(archive.covers(start, now: end))
        XCTAssertFalse(archive.covers(end, now: start))
        XCTAssertFalse(archive.covers(start, now: start.addingTimeInterval(3 * 86_400)))
    }
}
