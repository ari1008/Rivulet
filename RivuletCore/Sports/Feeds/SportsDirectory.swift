// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Every competition through one door: each question goes to the source that covers it.
nonisolated struct SportsDirectory: SportsFeed {
    private let espn: ESPNFeed
    private let euroLeague: EuroLeagueFeed
    private let sportsDB: SportsDBFeed

    init(http: SportsHTTP = .shared) {
        espn = ESPNFeed(http: http)
        euroLeague = EuroLeagueFeed(http: http)
        sportsDB = SportsDBFeed(http: http)
    }

    private func feed(for competition: Competition) -> (any SportsFeed)? {
        switch competition.source {
        case .espn: espn
        case .euroLeague: euroLeague
        case .sportsDB: sportsDB
        case .guideOnly: nil
        }
    }

    func events(in competition: Competition, during span: DateInterval) async throws -> [SportEvent] {
        try await feed(for: competition)?.events(in: competition, during: span)
            .filter { $0.start >= span.start && $0.start < span.end } ?? []
    }

    func teams(in competition: Competition) async throws -> [SportTeam] {
        // Players and drivers come from the tables, not from a list of teams.
        guard competition.sport != .tennis, competition.sport != .motorsport else { return [] }
        return try await feed(for: competition)?.teams(in: competition) ?? []
    }

    func schedule(of team: SportTeam, in competition: Competition) async throws -> [SportEvent] {
        try await feed(for: competition)?.schedule(of: team, in: competition) ?? []
    }

    func standings(in competition: Competition) async throws -> [StandingsTable] {
        try await feed(for: competition)?.standings(in: competition) ?? []
    }

    func recap(of event: SportEvent, in competition: Competition) async throws -> EventRecap {
        try await feed(for: competition)?.recap(of: event, in: competition) ?? EventRecap()
    }
}
