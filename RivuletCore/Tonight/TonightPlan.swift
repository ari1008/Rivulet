// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// What an evening holds: which matches, episodes and movies, in what order.
nonisolated enum TonightPlan {
    static let matchLimit = 10
    static let showLimit = 8

    /// From late afternoon until early morning. Before five, it is still the evening before.
    static func evening(of now: Date, calendar: Calendar = .current) -> DateInterval {
        let today = calendar.startOfDay(for: now)
        let isNight = calendar.component(.hour, from: now) < 5
        let day = isNight ? calendar.date(byAdding: .day, value: -1, to: today)! : today
        let start = calendar.date(bySettingHour: 17, minute: 0, second: 0, of: day)!
        let end = calendar.date(bySettingHour: 5, minute: 0, second: 0, of: calendar.date(byAdding: .day, value: 1, to: day)!)!
        return DateInterval(start: start, end: end)
    }

    /// Where the viewer's matches can be: what they follow, and every competition of their teams' sports, as a club also plays cups.
    static func competitions(teams: [SportTeam], followed: [Competition]) -> [Competition] {
        let sports = Set(teams.compactMap { $0.competition?.sport })
        return Competition.all.filter { $0.source != .guideOnly && (sports.contains($0.sport) || followed.contains($0)) }
    }

    /// The evening's matches: the viewer's teams first, then those on now, then by time.
    static func matches(_ events: [SportEvent], in evening: DateInterval, isMine: (SportEvent) -> Bool) -> [SportEvent] {
        let shown = events.filter { $0.state != .postponed && ($0.state == .live || ($0.hasTime && evening.contains($0.start))) }
        let ranked = shown.map { (event: $0, isMine: isMine($0)) }.sorted { a, b in
            if a.isMine != b.isMine { return a.isMine }
            if (a.event.state == .live) != (b.event.state == .live) { return a.event.state == .live }
            return (a.event.start, a.event.id) < (b.event.start, b.event.id)
        }
        return Array(ranked.map(\.event).prefix(matchLimit))
    }

    /// The next episode of each show being watched.
    static func episodes(_ continueWatching: [MediaItem]) -> [MediaItem] {
        var seen = Set<MediaItemRef>()
        return Array(continueWatching.filter { $0.kind == .episode && seen.insert($0.grandparentRef ?? $0.ref).inserted }.prefix(showLimit))
    }

    /// Movies to suggest one at a time: the Watchlist's, then the others, each group in an order that holds all evening.
    static func movies(watchlist: [MediaItem], others: [MediaItem], evening: DateInterval) -> [MediaItem] {
        var seen = Set<MediaItemRef>()
        func pick(_ items: [MediaItem]) -> [MediaItem] {
            items.filter { $0.kind == .movie && !$0.isFullyWatched && seen.insert($0.ref).inserted }
                .sorted { draw($0, evening) < draw($1, evening) }
        }
        return pick(watchlist) + pick(others)
    }

    /// A number that looks drawn at random, and is the same each time the page opens this evening.
    private static func draw(_ item: MediaItem, _ evening: DateInterval) -> UInt64 {
        let text = "\(item.ref.providerID)|\(item.ref.itemID)|\(Int(evening.start.timeIntervalSince1970))"
        return text.utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    }

    /// When a movie started now would be over; nil when its length is not known.
    static func end(of movie: MediaItem, from now: Date) -> Date? {
        guard let runtime = movie.runtime, runtime > 0 else { return nil }
        return now.addingTimeInterval(max(0, runtime - movie.userState.viewOffset))
    }

    /// The first of `matches` still to start, when the movie would be over before it.
    static func matchAfter(_ end: Date, now: Date, matches: [SportEvent]) -> SportEvent? {
        let next = matches.filter { $0.state == .scheduled && $0.start > now }.min { $0.start < $1.start }
        return next.flatMap { end <= $0.start ? $0 : nil }
    }
}
