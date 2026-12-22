// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// EuroLeague Basketball's own API: EuroLeague and EuroCup, the whole season in one answer.
nonisolated struct EuroLeagueFeed: SportsFeed {
    private static let site = "https://api-live.euroleague.net"
    var http = SportsHTTP.shared

    func events(in competition: Competition, during span: DateInterval) async throws -> [SportEvent] {
        try await season(competition).filter { $0.start >= span.start && $0.start < span.end }
    }

    func schedule(of team: SportTeam, in competition: Competition) async throws -> [SportEvent] {
        try await season(competition).filter { $0.involves(team.id) }
    }

    func teams(in competition: Competition) async throws -> [SportTeam] {
        let sides = try await season(competition).flatMap(\.sides)
        return Set(sides.map(\.team)).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func standings(in competition: Competition) async throws -> [StandingsTable] {
        let games = try await games(competition)
        guard let round = games.filter({ $0.played == true && $0.phaseType?.code == "RS" }).compactMap(\.round).max() else { return [] }
        let url = URL(string: "\(Self.site)/v3/competitions/\(try base(competition))/rounds/\(round)/basicstandings")!
        let answer = try await http.json(Answer.Standings.self, from: url, maxAge: 1800)
        let rows = answer.teams.map { row in
            StandingsTable.Row(team: Self.team(row.club, competition), rank: row.position, played: row.gamesPlayed.map(String.init),
                               record: "\(row.gamesWon ?? 0)-\(row.gamesLost ?? 0)", difference: row.pointsDifference, points: row.winPercentage)
        }
        return [StandingsTable(name: competition.name, rows: rows)]
    }

    // MARK: Season

    private func season(_ competition: Competition) async throws -> [SportEvent] {
        try await games(competition).compactMap { Self.event($0, competition, now: Date()) }.sorted { $0.start < $1.start }
    }

    private func games(_ competition: Competition) async throws -> [Answer.Game] {
        let url = URL(string: "\(Self.site)/v2/competitions/\(try base(competition))/games")!
        return try await http.json(Answer.Games.self, from: url, maxAge: 60).data
    }

    /// "E/seasons/E2026". A season is named by the year it starts, in the summer.
    private func base(_ competition: Competition) throws -> String {
        guard case .euroLeague(let code) = competition.source else { throw SportsFeedError.notCovered }
        return "\(code)/seasons/\(code)\(SportsSeason.startYear(at: Date()))"
    }

    static func event(_ game: Answer.Game, _ competition: Competition, now: Date) -> SportEvent? {
        guard let start = ESPNFeed.date(game.utcDate) else { return nil }
        let played = game.played == true
        // The API says played or not; a game lasts about two hours.
        let isLive = !played && start <= now && now < start.addingTimeInterval(2.5 * 3600)
        func side(_ side: Answer.Side, against other: Answer.Side) -> SportEvent.Side {
            let hasScore = played || (isLive && (side.score ?? 0) + (other.score ?? 0) > 0)
            return SportEvent.Side(team: team(side.club, competition), score: hasScore ? side.score.map(String.init) : nil,
                                   isWinner: played && (side.score ?? 0) > (other.score ?? 0))
        }
        return SportEvent(id: "euroleague/\(game.identifier)", competitionId: competition.id, title: nil, stage: game.roundName,
                          start: start, hasTime: game.confirmedHour ?? true, state: played ? .finished : isLive ? .live : .scheduled,
                          clock: nil, sides: [side(game.local, against: game.road), side(game.road, against: game.local)], isRace: false)
    }

    private static func team(_ club: Answer.Club, _ competition: Competition) -> SportTeam {
        SportTeam(id: "euroleague/\(club.code)", competitionId: competition.id, name: club.name,
                  shortName: club.abbreviatedName ?? club.name, logo: club.images?.crest.flatMap(URL.init(string:)), color: nil)
    }

    enum Answer {
        struct Games: Decodable, Sendable { let data: [Game] }
        struct Game: Decodable, Sendable {
            struct Phase: Decodable, Sendable { let code: String? }
            let identifier: String
            let round: Int?
            let roundName: String?
            let phaseType: Phase?
            let played: Bool?
            let confirmedHour: Bool?
            let utcDate: String?
            let local: Side
            let road: Side
        }
        struct Side: Decodable, Sendable { let club: Club; let score: Int? }
        struct Club: Decodable, Sendable {
            struct Images: Decodable, Sendable { let crest: String? }
            let code: String
            let name: String
            let abbreviatedName: String?
            let images: Images?
        }
        struct Standings: Decodable, Sendable { let teams: [Row] }
        struct Row: Decodable, Sendable {
            let position: Int
            let gamesPlayed: Int?
            let gamesWon: Int?
            let gamesLost: Int?
            let pointsDifference: String?
            let winPercentage: String?
            let club: Club
        }
    }
}

nonisolated enum SportsSeason {
    /// The year a winter season began: 2026 for 2026-27.
    static func startYear(at date: Date) -> Int {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
        return parts.month! >= 7 ? parts.year! : parts.year! - 1
    }
}
