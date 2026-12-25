// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

final class GuidePeriodTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
    }

    private func program(_ id: String, _ start: Date, _ end: Date) -> UnifiedProgram {
        UnifiedProgram(id: id, channelId: "c", title: id, startTime: start, endTime: end)
    }

    func testOffersTheEveningThenEachDayTheGuideReaches() {
        XCTAssertEqual(GuidePeriod.all(from: at(10, 14), through: at(12, 12), calendar: calendar), [.now, .tonight, .day(at(11, 0))])
    }

    func testLeavesOutAnEveningAlreadyUnderWay() {
        XCTAssertEqual(GuidePeriod.all(from: at(10, 21), through: at(11, 22), calendar: calendar), [.now, .day(at(11, 0))])
        XCTAssertEqual(GuidePeriod.all(from: at(10, 21), through: at(10, 21), calendar: calendar), [.now])
    }

    func testNowOpensOnWhatIsOn() {
        let guide = [program("gone", at(10, 12), at(10, 13)), program("on", at(10, 13), at(10, 15)), program("next", at(10, 15), at(10, 16))]
        let listing = GuidePeriod.now.listing(of: guide, now: at(10, 14), calendar: calendar)
        XCTAssertEqual(listing.programmes.map(\.id), ["on", "next"])
        XCTAssertEqual(listing.opening?.id, "on")
    }

    func testTonightOpensOnTheEveningWithTheAfternoonAbove() {
        let guide = [program("on", at(10, 13), at(10, 20)), program("film", at(10, 20), at(10, 22)), program("late", at(10, 22), at(10, 23))]
        let listing = GuidePeriod.tonight.listing(of: guide, now: at(10, 14), calendar: calendar)
        XCTAssertEqual(listing.programmes.map(\.id), ["on", "film", "late"])
        XCTAssertEqual(listing.opening?.id, "film")
    }

    func testADayRunsFromMorningToMorning() {
        let guide = [program("night", at(11, 2), at(11, 6)), program("morning", at(11, 6), at(11, 20)),
                     program("film", at(11, 20), at(12, 1)), program("after", at(12, 1), at(12, 6)), program("next", at(12, 6), at(12, 8))]
        let listing = GuidePeriod.day(at(11, 0)).listing(of: guide, now: at(10, 14), calendar: calendar)
        XCTAssertEqual(listing.programmes.map(\.id), ["morning", "film", "after"])
        XCTAssertEqual(listing.opening?.id, "film")
    }

    func testAGuideThatStopsBeforeTheEveningOpensAtItsStart() {
        let guide = [program("on", at(10, 13), at(10, 15))]
        XCTAssertEqual(GuidePeriod.tonight.listing(of: guide, now: at(10, 14), calendar: calendar).opening?.id, "on")
        XCTAssertNil(GuidePeriod.now.listing(of: [], now: at(10, 14), calendar: calendar).opening)
    }
}
