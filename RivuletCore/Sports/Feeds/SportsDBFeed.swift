// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// TheSportsDB with its free public key: French basketball, handball and the WEC.
/// The key serves one round at a time and few requests a minute, and has no live scores,
/// so this reads the rounds around today, spaced out, and keeps them for hours.
nonisolated struct SportsDBFeed: SportsFeed {
    private static let site = "https://www.thesportsdb.com/api/v1/json/123"
    var http = SportsHTTP.shared

    func events(in competition: Competition, during span: DateInterval) async throws -> [SportEvent] {
        let known = competition.sport == .motorsport
            ? try await calendar(competition)
            : try await roundsAroundToday(competition)
        return known.filter { $0.start >= span.start && $0.start < span.end }
    }

    /// A championship's season is short enough to come whole.
    private func calendar(_ competition: Competition) async throws -> [SportEvent] {
        let year = Calendar.current.component(.year, from: Date())
        var found: [SportEvent] = []
        for season in [year, year + 1] { found += try await get("eventsseason.php?id=\(try id(competition))&s=\(season)", competition) }
        return found
    }

    private func roundsAroundToday(_ competition: Competition) async throws -> [SportEvent] {
        let id = try id(competition)
        let next: Answer = try await answer("eventsnextleague.php?id=\(id)")
        guard let coming = next.events?.first, let round = coming.intRound.flatMap(Int.init), let season = coming.strSeason else { return [] }
        var found: [SportEvent] = []
        for number in [round, round - 1, round + 1] where number > 0 {
            found += try await get("eventsround.php?id=\(id)&r=\(number)&s=\(season)", competition)
        }
        return found.sorted { $0.start < $1.start }
    }

    private func get(_ path: String, _ competition: Competition) async throws -> [SportEvent] {
        try await answer(path).events?.compactMap { Self.event($0, competition, now: Date()) } ?? []
    }

    private func answer(_ path: String) async throws -> Answer {
        try await http.json(Answer.self, from: URL(string: "\(Self.site)/\(path)")!, maxAge: 3 * 3600, spacing: 2.5)
    }

    private func id(_ competition: Competition) throws -> Int {
        guard case .sportsDB(let id) = competition.source else { throw SportsFeedError.notCovered }
        return id
    }

    static func event(_ event: Answer.Event, _ competition: Competition, now: Date) -> SportEvent? {
        guard let start = event.strTimestamp.flatMap({ ESPNFeed.date($0.hasSuffix("Z") ? $0 : $0 + "Z") }) else { return nil }
        let isRace = competition.sport == .motorsport
        let length: TimeInterval = isRace ? 6 * 3600 : 2 * 3600
        let hasTime = event.strTime.map { $0 != "00:00:00" } ?? false
        let state: SportEvent.State = if event.strPostponed == "yes" { .postponed }
            else if event.intHomeScore != nil || ["FT", "AOT", "AET", "Match Finished"].contains(event.strStatus) { .finished }
            else if hasTime, start <= now, now < start.addingTimeInterval(length) { .live }
            else if start.addingTimeInterval(hasTime ? length : 86_400) <= now { .finished }
            else { .scheduled }
        func side(_ id: String?, _ name: String?, _ badge: String?, _ score: String?, _ other: String?) -> SportEvent.Side? {
            guard let id, let name else { return nil }
            let team = SportTeam(id: "sportsdb/\(id)", competitionId: competition.id, name: name, shortName: shortName(name),
                                 logo: badge.flatMap(URL.init(string:)), color: nil)
            let isWinner = (score.flatMap(Int.init) ?? 0) > (other.flatMap(Int.init) ?? 0)
            return SportEvent.Side(team: team, score: score, isWinner: isWinner)
        }
        let sides = isRace ? [] : [
            side(event.idHomeTeam, event.strHomeTeam, event.strHomeTeamBadge, event.intHomeScore, event.intAwayScore),
            side(event.idAwayTeam, event.strAwayTeam, event.strAwayTeamBadge, event.intAwayScore, event.intHomeScore),
        ].compactMap { $0 }
        guard isRace || sides.count == 2 else { return nil }
        return SportEvent(id: "sportsdb/\(event.idEvent)", competitionId: competition.id, title: isRace ? event.strEvent : nil,
                          stage: isRace ? nil : event.intRound.map { String(localized: "Round \($0)") },
                          start: start, hasTime: hasTime, state: state, clock: nil, sides: sides, isRace: isRace)
    }

    /// "Paris Saint-Germain Handball" is "Paris Saint-Germain" among handball teams.
    private static func shortName(_ name: String) -> String {
        name.replacing(/(?i)\s+(handball|basket(-?ball)?|HB)$/, with: "")
    }

    struct Answer: Decodable, Sendable {
        struct Event: Decodable, Sendable {
            let idEvent: String
            let strEvent: String?
            let strTimestamp: String?
            let strTime: String?
            let strSeason: String?
            let intRound: String?
            let strStatus: String?
            let strPostponed: String?
            let idHomeTeam: String?
            let idAwayTeam: String?
            let strHomeTeam: String?
            let strAwayTeam: String?
            let strHomeTeamBadge: String?
            let strAwayTeamBadge: String?
            let intHomeScore: String?
            let intAwayScore: String?
        }
        let events: [Event]?
    }
}
