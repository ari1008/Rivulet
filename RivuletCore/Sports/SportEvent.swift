// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// A club or national team. Saved whole when followed, so its page opens before anything loads.
nonisolated struct SportTeam: Hashable, Codable, Identifiable, Sendable {
    /// Source and sport first ("espn/soccer/160"): a club keeps one id in all its competitions.
    let id: String
    /// The competition whose source knows the team.
    let competitionId: String
    let name: String
    let shortName: String
    let logo: URL?
    /// The club's color as "RRGGBB".
    let color: String?

    var competition: Competition? { Competition.with(id: competitionId) }

    /// The club's color, dark enough for white text; nil when unknown.
    var tintComponents: (red: Double, green: Double, blue: Double)? {
        guard let color, color.count == 6, let value = UInt32(color, radix: 16) else { return nil }
        let parts = [16, 8, 0].map { Double((value >> UInt32($0)) & 0xFF) / 255 }
        let brightest = parts.max() ?? 0
        let scale = brightest > 0.65 ? 0.65 / brightest : 1
        return (parts[0] * scale, parts[1] * scale, parts[2] * scale)
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// A match, or one session of a race weekend.
nonisolated struct SportEvent: Hashable, Identifiable, Sendable {
    enum State: Hashable, Sendable { case scheduled, live, finished, postponed }

    /// A match's home or away side; for a race, a line of the classification.
    struct Side: Hashable, Sendable {
        let team: SportTeam
        var score: String?
        var isWinner = false
        /// Points by quarter, half or set.
        var periods: [String] = []
    }

    let id: String
    let competitionId: String
    /// The race or tournament ("Bahrain Grand Prix"); nil for a plain match.
    let title: String?
    /// "Qualifying", "Round 14".
    let stage: String?
    let start: Date
    /// False when only the day is known.
    var hasTime = true
    let state: State
    /// The clock of a live event: "63'", "11:23 - 2nd".
    let clock: String?
    /// Home first. A race lists its classification.
    let sides: [Side]
    let isRace: Bool
    /// The broadcasters its source announces ("ESPN2"), American ones for most competitions.
    var networks: [String] = []

    var competition: Competition? { Competition.with(id: competitionId) }
    var home: Side? { isRace ? nil : sides.first }
    var away: Side? { !isRace && sides.count > 1 ? sides[1] : nil }

    var name: String {
        if let home, let away { return "\(home.team.shortName) – \(away.team.shortName)" }
        return [title, stage].compactMap { $0 }.joined(separator: " · ")
    }

    /// What to say when no channel is known to show it.
    var noChannelText: String {
        networks.isEmpty ? String(localized: "No channel in your guide names this event yet.")
            : String(localized: "Announced on \(networks.formatted(.list(type: .and))). None of your channels carries that name.")
    }

    func involves(_ teamId: String) -> Bool { !isRace && sides.contains { $0.team.id == teamId } }
}

/// One table: a league, a conference, a drivers' championship.
nonisolated struct StandingsTable: Identifiable, Sendable {
    struct Row: Identifiable, Sendable {
        let team: SportTeam
        let rank: Int
        let played: String?
        /// Wins, draws and losses as the sport writes them: "11-2-1".
        let record: String?
        let difference: String?
        let points: String?
        var id: String { team.id }
    }

    let name: String
    let rows: [Row]
    var id: String { name }
}

/// What happened in a match: its key moments and figures.
nonisolated struct EventRecap: Sendable {
    struct Moment: Identifiable, Sendable {
        enum Kind: Sendable { case score, redCard }
        let id: String
        let kind: Kind
        let clock: String
        let player: String?
        let isHome: Bool
    }

    struct Figure: Identifiable, Sendable {
        enum Kind: String, CaseIterable, Sendable {
            case possession, shots, shotsOnTarget, corners, fouls, yellowCards, redCards
            case fieldGoals, threePoints, freeThrows, rebounds, assists, steals, blocks, turnovers
            case totalYards, passingYards, rushingYards, firstDowns
        }
        let kind: Kind
        let home: String
        let away: String
        var id: Kind { kind }
    }

    var moments: [Moment] = []
    var figures: [Figure] = []
    var isEmpty: Bool { moments.isEmpty && figures.isEmpty }
}
