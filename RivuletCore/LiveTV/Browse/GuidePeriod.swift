// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// A part of the guide to jump to.
nonisolated enum GuidePeriod: Hashable, Sendable {
    case now
    case tonight
    /// By its first moment.
    case day(Date)

    /// Now, the coming evening, then each day the guide reaches.
    static func all(from now: Date, through end: Date, calendar: Calendar = .current) -> [GuidePeriod] {
        [.now] + evenings(from: now, through: end, calendar: calendar).map {
            calendar.isDate($0, inSameDayAs: now) ? .tonight : .day(calendar.startOfDay(for: $0))
        }
    }

    /// 20:30 on each day up to `end`, less the one already gone: that is when people watch.
    static func evenings(from now: Date, through end: Date, calendar: Calendar = .current) -> [Date] {
        (0...LiveTVDataStore.epgMaxHoursAhead / 24).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: now).flatMap { evening(of: $0, calendar: calendar) }
        }
        .filter { $0 > now && $0 < end }
    }

    /// The hour to go to; nil for the current time.
    func start(now: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .now: nil
        case .tonight: Self.evening(of: now, calendar: calendar)
        case .day(let start): Self.evening(of: start, calendar: calendar)
        }
    }

    /// The one a moment of the guide belongs to.
    static func containing(_ date: Date, now: Date, calendar: Calendar = .current) -> GuidePeriod {
        guard date > now, calendar.startOfDay(for: date) > calendar.startOfDay(for: now) else {
            // From half past eight on, now is the evening.
            guard let evening = evening(of: now, calendar: calendar), now < evening, date >= evening else { return .now }
            return .tonight
        }
        return .day(calendar.startOfDay(for: date))
    }

    func title(now: Date = Date(), calendar: Calendar = .current) -> String {
        switch self {
        case .now: String(localized: "Now")
        case .tonight: String(localized: "Tonight")
        case .day(let start):
            calendar.date(byAdding: .day, value: 1, to: now).map { calendar.isDate(start, inSameDayAs: $0) } == true
                ? String(localized: "Tomorrow")
                : start.formatted(.dateTime.weekday(.wide).day()).localizedCapitalized
        }
    }

    private static func evening(of day: Date, calendar: Calendar) -> Date? {
        calendar.date(bySettingHour: 20, minute: 30, second: 0, of: day)
    }
}
