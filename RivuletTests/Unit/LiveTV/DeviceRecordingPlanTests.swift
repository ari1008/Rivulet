// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class DeviceRecordingPlanTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()

    /// Monday 21 December 2026 plus `day` days.
    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 21 + day, hour: hour, minute: minute))!
    }

    private func plan(weekdays: Set<Int> = [], early: Int = 0, late: Int = 0, minutes: Int = 60) -> DeviceRecordingPlan {
        DeviceRecordingPlan(channelId: "c", channelName: "C", title: "T", start: date(0, 21), minutes: minutes,
                            weekdays: weekdays, startEarlyMinutes: early, endLateMinutes: late)
    }

    func test_marginsWidenTheWindow() {
        let window = plan(early: 5, late: 30).window(openOrNextAt: date(0, 12), calendar: calendar)
        XCTAssertEqual(window, DateInterval(start: date(0, 20, 55), end: date(0, 22, 30)))
    }

    func test_aSingleRecordingEndsForGood() {
        XCTAssertNotNil(plan().window(openOrNextAt: date(0, 21, 59), calendar: calendar))
        XCTAssertNil(plan().window(openOrNextAt: date(0, 22), calendar: calendar))
    }

    func test_aRepeatComesBackOnItsDays() {
        let plan = plan(weekdays: [2, 5]) // Monday and Thursday
        XCTAssertEqual(plan.window(openOrNextAt: date(0, 22, 30), calendar: calendar)?.start, date(3, 21))
        XCTAssertEqual(plan.window(openOrNextAt: date(3, 23), calendar: calendar)?.start, date(7, 21))
        // Never before the first airing.
        XCTAssertEqual(plan.window(openOrNextAt: date(-30, 12), calendar: calendar)?.start, date(0, 21))
    }

    func test_aRepeatRunningPastMidnightIsStillOpen() {
        let plan = plan(weekdays: [2], minutes: 240)
        XCTAssertEqual(plan.window(openOrNextAt: date(1, 0, 30), calendar: calendar)?.start, date(0, 21))
    }

    func test_coversOnlyItsChannelsProgramme() {
        func program(_ channel: String, _ from: Date, _ to: Date) -> UnifiedProgram {
            UnifiedProgram(id: "p", channelId: channel, title: "p", startTime: from, endTime: to)
        }
        XCTAssertTrue(plan().covers(program("c", date(0, 21), date(0, 22)), calendar: calendar))
        XCTAssertFalse(plan().covers(program("c", date(0, 22), date(0, 23)), calendar: calendar))
        XCTAssertFalse(plan().covers(program("d", date(0, 21), date(0, 22)), calendar: calendar))
    }
}
