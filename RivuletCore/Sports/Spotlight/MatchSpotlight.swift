// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// How a match stands: the part of a score display that changes.
nonisolated struct MatchScore: Codable, Hashable, Sendable {
    enum Phase: String, Codable, Sendable { case scheduled, live, finished }

    let phase: Phase
    let home: String?
    let away: String?
    let clock: String?

    init(_ event: SportEvent) {
        phase = switch event.state {
        case .scheduled: .scheduled
        case .live: .live
        case .finished, .postponed: .finished
        }
        home = event.home?.score
        away = event.away?.score
        clock = event.clock
    }

    /// "2 – 1", or nil before the start.
    var line: String? {
        guard let home, let away else { return nil }
        return "\(home) – \(away)"
    }
}

/// Which of a team's matches to show, and when to look again.
nonisolated enum MatchSpotlight {
    /// A result stays up this long after the start, before the next match takes its place.
    private static let resultStays: TimeInterval = 12 * 3600

    /// The match being played, else the one just over, else the next one, else the last one.
    static func pick(from events: [SportEvent], now: Date = Date()) -> SportEvent? {
        let matches = events.filter { !$0.isRace && $0.state != .postponed }.sorted { $0.start < $1.start }
        return matches.first { $0.state == .live }
            ?? matches.last { $0.state == .finished && now.timeIntervalSince($0.start) < resultStays }
            // A source can be late to say a match has begun.
            ?? matches.first { $0.state == .scheduled && $0.start > now.addingTimeInterval(-3 * 3600) }
            ?? matches.last { $0.state == .finished }
    }

    /// Live matches first, then the nearest in time; each match once, though two followed teams play it.
    static func ordered(_ picks: [SportEvent], now: Date = Date()) -> [SportEvent] {
        var seen = Set<String>()
        return picks.filter { seen.insert($0.id).inserted }.sorted {
            if ($0.state == .live) != ($1.state == .live) { return $0.state == .live }
            return abs($0.start.timeIntervalSince(now)) < abs($1.start.timeIntervalSince(now))
        }
    }

    /// iOS gives a widget a few dozen refreshes a day, so they go to the matches being played.
    static func nextLook(after events: [SportEvent], now: Date = Date()) -> Date {
        let waits = events.map { event -> TimeInterval in
            switch event.state {
            case .live: 10 * 60
            case .scheduled: min(max(event.start.timeIntervalSince(now) + 60, 5 * 60), 6 * 3600)
            case .finished, .postponed: 3 * 3600
            }
        }
        return now.addingTimeInterval(waits.min() ?? 6 * 3600)
    }
}
