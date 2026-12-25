// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The part of the guide to show, picked above its columns.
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

    /// What one channel shows then, and which programme to open on.
    func listing(of guide: [UnifiedProgram], now: Date, calendar: Calendar = .current) -> (programmes: [UnifiedProgram], opening: UnifiedProgram?) {
        let programmes: [UnifiedProgram], opening: Date?
        switch self {
        case .now:
            programmes = guide.filter { $0.endTime > now }
            opening = nil
        case .tonight:
            programmes = guide.filter { $0.endTime > now }
            opening = Self.evening(of: now, calendar: calendar)
        case .day(let start):
            // Television's day runs from morning to morning.
            let morning = calendar.date(byAdding: .hour, value: 6, to: start) ?? start
            let next = calendar.date(byAdding: .day, value: 1, to: morning) ?? morning
            programmes = guide.filter { $0.endTime > max(morning, now) && $0.startTime < next }
            opening = Self.evening(of: start, calendar: calendar)
        }
        return (programmes, opening.flatMap { date in programmes.first { $0.endTime > date } } ?? programmes.first)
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
