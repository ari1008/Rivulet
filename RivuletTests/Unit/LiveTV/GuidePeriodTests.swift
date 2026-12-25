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

    func testOffersTheEveningThenEachDayTheGuideReaches() {
        XCTAssertEqual(GuidePeriod.all(from: at(10, 14), through: at(12, 12), calendar: calendar), [.now, .tonight, .day(at(11, 0))])
    }

    func testLeavesOutAnEveningAlreadyUnderWay() {
        XCTAssertEqual(GuidePeriod.all(from: at(10, 21), through: at(11, 22), calendar: calendar), [.now, .day(at(11, 0))])
        XCTAssertEqual(GuidePeriod.all(from: at(10, 21), through: at(10, 21), calendar: calendar), [.now])
    }

    func testEachOpensOnItsEvening() {
        XCTAssertNil(GuidePeriod.now.start(now: at(10, 14), calendar: calendar))
        XCTAssertEqual(GuidePeriod.tonight.start(now: at(10, 14), calendar: calendar), at(10, 20, 30))
        XCTAssertEqual(GuidePeriod.day(at(12, 0)).start(now: at(10, 14), calendar: calendar), at(12, 20, 30))
    }

    func testAMomentBelongsToTheChoiceThatShowsIt() {
        func period(_ date: Date, now: Date) -> GuidePeriod { GuidePeriod.containing(date, now: now, calendar: calendar) }
        XCTAssertEqual(period(at(10, 12), now: at(10, 14)), .now)
        XCTAssertEqual(period(at(10, 20), now: at(10, 14)), .now)
        XCTAssertEqual(period(at(10, 20, 30), now: at(10, 14)), .tonight)
        XCTAssertEqual(period(at(11, 0), now: at(10, 14)), .day(at(11, 0)))
        // There is no Tonight to pick once it has begun.
        XCTAssertEqual(period(at(10, 22), now: at(10, 21)), .now)
        // Just after midnight, the two hours of history are yesterday's.
        XCTAssertEqual(period(at(10, 23), now: at(11, 0, 30)), .now)
    }
}
