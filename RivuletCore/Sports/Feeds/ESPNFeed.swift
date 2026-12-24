// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// ESPN's public scoreboards: https://site.api.espn.com. No key; not documented by ESPN,
/// so every field is optional and an event that lacks what it needs is skipped.
nonisolated struct ESPNFeed: SportsFeed {
    private static let site = "https://site.api.espn.com/apis"
    var http = SportsHTTP.shared

    // MARK: Requests

    func events(in competition: Competition, during span: DateInterval) async throws -> [SportEvent] {
        let path = try path(of: competition)
        let isNow = span.contains(Date())
        return try await withThrowingTaskGroup(of: [SportEvent].self) { group in
            for dates in Self.dateQueries(for: span, wholeMonths: Self.fitsMonths(competition)) {
                group.addTask {
                    let url = URL(string: "\(Self.site)/site/v2/sports/\(path)/scoreboard?dates=\(dates)&limit=500")!
                    let board = try await http.json(ESPN.Board.self, from: url, maxAge: isNow ? 25 : 1800)
                    return board.events.elements.flatMap { Self.events($0, competition: competition) }
                }
            }
            var found: [String: SportEvent] = [:]
            for try await events in group { for event in events { found[event.id] = event } }
            return found.values.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        }
    }

    func teams(in competition: Competition) async throws -> [SportTeam] {
        let url = URL(string: "\(Self.site)/site/v2/sports/\(try path(of: competition))/teams?limit=400")!
        let list = try await http.json(ESPN.TeamList.self, from: url, maxAge: 86_400)
        return list.sports.first?.leagues.first?.teams.map { Self.team($0.team, competition: competition) } ?? []
    }

    func schedule(of team: SportTeam, in competition: Competition) async throws -> [SportEvent] {
        let path = try path(of: competition)
        // Rugby has no team schedule.
        if competition.sport == .rugby { return try await eventsAround(team, competition) }
        // Football lists a club's matches in every cup under "all".
        let scope = competition.sport == .football ? "soccer/all" : path
        let base = "\(Self.site)/site/v2/sports/\(scope)/teams/\(Self.rawId(team.id))/schedule"
        let urls = competition.sport == .football ? [base, base + "?fixture=true"] : [base]
        var found: [SportEvent] = []
        for url in urls {
            let schedule = try await http.json(ESPN.Board.self, from: URL(string: url)!, maxAge: 600)
            found += schedule.events.elements.flatMap { Self.events($0, competition: competition) }
        }
        return found.sorted { $0.start < $1.start }
    }

    private func eventsAround(_ team: SportTeam, _ competition: Competition) async throws -> [SportEvent] {
        let day: TimeInterval = 86_400
        let span = DateInterval(start: Date(timeIntervalSinceNow: -45 * day), end: Date(timeIntervalSinceNow: 60 * day))
        return try await events(in: competition, during: span).filter { $0.involves(team.id) }
    }

    func standings(in competition: Competition) async throws -> [StandingsTable] {
        // Tennis ranks players elsewhere.
        guard competition.sport != .tennis else { return [] }
        let url = URL(string: "\(Self.site)/v2/sports/\(try path(of: competition))/standings")!
        let answer = try await http.json(ESPN.Standings.self, from: url, maxAge: 1800)
        return Self.tables(answer, competition: competition)
    }

    func recap(of event: SportEvent, in competition: Competition) async throws -> EventRecap {
        guard !event.isRace, competition.sport != .tennis else { return EventRecap() }
        let url = URL(string: "\(Self.site)/site/v2/sports/\(try path(of: competition))/summary?event=\(Self.rawId(event.id))")!
        let summary = try await http.json(ESPN.Summary.self, from: url, maxAge: event.state == .live ? 25 : 1800)
        return Self.recap(summary, event: event)
    }

    private func path(of competition: Competition) throws -> String {
        guard case .espn(let path) = competition.source else { throw SportsFeedError.notCovered }
        return path
    }

    // MARK: Dates

    /// Boards small enough to ask for a month at a time, which makes changing days instant.
    private static func fitsMonths(_ competition: Competition) -> Bool {
        switch competition.sport {
        case .football, .rugby, .motorsport: true
        case .basketball, .americanFootball, .handball, .tennis: false
        }
    }

    /// ESPN files an event under its day in New York.
    static func dateQueries(for span: DateInterval, wholeMonths: Bool) -> [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let unit: Calendar.Component = wholeMonths ? .month : .day
        // An end at midnight exactly belongs to the day before.
        let last = max(span.start, span.end.addingTimeInterval(-1))
        var queries: [String] = []
        var cursor = calendar.dateInterval(of: unit, for: span.start)!.start
        while cursor <= last {
            let parts = calendar.dateComponents([.year, .month, .day], from: cursor)
            let month = String(format: "%04d%02d", parts.year!, parts.month!)
            queries.append(wholeMonths ? month : month + String(format: "%02d", parts.day!))
            cursor = calendar.date(byAdding: unit, value: 1, to: cursor)!
        }
        return queries
    }

    // MARK: Mapping

    static func events(_ event: ESPN.Event, competition: Competition) -> [SportEvent] {
        // A club's schedule crosses competitions.
        let competition = event.league.flatMap { league in
            Competition.all.first { $0.source == .espn("soccer/\(league.slug)") }
        } ?? competition
        let stage = competition.sport == .football ? event.league?.name : nil
        switch competition.sport {
        case .motorsport:
            return event.competitions.elements.compactMap { map($0, of: event, competition: competition, stage: sessionName($0), isRace: true) }
        case .tennis:
            return (event.groupings?.elements ?? []).flatMap { group in
                group.competitions.elements.compactMap {
                    map($0, of: event, competition: competition, stage: group.grouping?.displayName, isRace: false)
                }
            }
        default:
            return event.competitions.elements.prefix(1).compactMap {
                map($0, of: event, competition: competition, stage: stage, isRace: false)
            }
        }
    }

    private static func map(_ match: ESPN.Competition, of event: ESPN.Event, competition: Competition,
                            stage: String?, isRace: Bool) -> SportEvent? {
        guard let start = date(match.date ?? event.date) else { return nil }
        let status = match.status ?? event.status
        var sides = match.competitors.elements.compactMap { side($0, competition: competition) }
        if !isRace {
            guard sides.count == 2 else { return nil }
            if match.competitors.elements.first?.homeAway == "away" { sides.reverse() }
        }
        let state = state(status?.type)
        // Boards give a coming match "0" on each side.
        if state == .scheduled { for index in sides.indices { sides[index].score = nil } }
        return SportEvent(
            id: prefix(competition) + (match.id ?? event.id), competitionId: competition.id,
            title: isRace || competition.sport == .tennis ? event.shortName ?? event.name : nil,
            stage: stage, start: start, hasTime: match.timeValid ?? true, state: state,
            clock: state == .live ? status.flatMap { clock($0, in: competition) } : nil,
            // A session lists its entrants before it runs, in no order that means anything.
            sides: isRace && state == .scheduled ? [] : sides, isRace: isRace, networks: networks(of: match))
    }

    /// Each broadcaster once, in ESPN's order.
    private static func networks(of match: ESPN.Competition) -> [String] {
        var seen = Set<String>()
        return ((match.broadcasts?.names ?? []) + (match.geoBroadcasts?.names ?? [])).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// "63'", "Half-time", "Q2 8:01", "End of Q3". The boards write all but the first in English words.
    static func clock(_ status: ESPN.Status, in competition: Competition) -> String? {
        if status.type?.name == "STATUS_HALFTIME" { return String(localized: "Half-time") }
        guard let clock = status.displayClock, let period = status.period, period > 0,
              competition.sport == .basketball || competition.sport == .americanFootball,
              let name = status.type?.name, ["STATUS_IN_PROGRESS", "STATUS_END_PERIOD"].contains(name)
        else { return status.type?.shortDetail ?? status.displayClock }
        let halves = competition.id == "ncaa-basketball"
        if name == "STATUS_END_PERIOD" {
            if period > (halves ? 2 : 4) { return String(localized: "End of OT") }
            return halves ? String(localized: "End of H\(period)") : String(localized: "End of Q\(period)")
        }
        if period > (halves ? 2 : 4) { return String(localized: "OT \(clock)") }
        return halves ? String(localized: "H\(period) \(clock)") : String(localized: "Q\(period) \(clock)")
    }

    private static func side(_ competitor: ESPN.Competitor, competition: Competition) -> SportEvent.Side? {
        let team: SportTeam
        if let found = competitor.team {
            team = Self.team(found, competition: competition)
        } else if let athlete = competitor.athlete {
            team = Self.athlete(athlete, id: competitor.id, competition: competition)
        } else {
            return nil
        }
        return SportEvent.Side(team: team, score: competitor.score?.text, isWinner: competitor.winner ?? false,
                               periods: competitor.linescores?.elements.compactMap(\.text) ?? [])
    }

    static func team(_ team: ESPN.Team, competition: Competition) -> SportTeam {
        let name = team.displayName ?? team.name ?? team.abbreviation ?? "?"
        return SportTeam(id: prefix(competition) + (team.id ?? name), competitionId: competition.id, name: name,
                         shortName: team.shortDisplayName ?? name,
                         logo: (team.logo ?? team.logos?.elements.first?.href).flatMap(URL.init(string:)), color: team.color)
    }

    private static func athlete(_ athlete: ESPN.Athlete, id: String?, competition: Competition) -> SportTeam {
        let name = athlete.displayName ?? "?"
        return SportTeam(id: prefix(competition) + (id ?? athlete.id ?? name), competitionId: competition.id, name: name,
                         shortName: athlete.shortName ?? name, logo: athlete.flag?.href.flatMap(URL.init(string:)), color: nil)
    }

    private static func state(_ type: ESPN.StatusType?) -> SportEvent.State {
        if ["STATUS_POSTPONED", "STATUS_CANCELED", "STATUS_ABANDONED"].contains(type?.name) { return .postponed }
        return switch type?.state {
        case "in": .live
        case "post": .finished
        default: .scheduled
        }
    }

    private static func sessionName(_ session: ESPN.Competition) -> String? {
        switch session.type?.abbreviation {
        case "FP1": String(localized: "Practice 1")
        case "FP2": String(localized: "Practice 2")
        case "FP3": String(localized: "Practice 3")
        case "Qual": String(localized: "Qualifying")
        case "SS": String(localized: "Sprint Qualifying")
        case "SR": String(localized: "Sprint")
        case "Race": String(localized: "Race")
        case let other: other
        }
    }

    static func tables(_ answer: ESPN.Standings, competition: Competition) -> [StandingsTable] {
        let groups = answer.children?.elements ?? []
        return groups.compactMap { group in
            let entries = group.standings?.entries.elements ?? []
            // The Champions Cup and the like leave the rank out: the order then is the ranking.
            let rows = entries.enumerated().compactMap { index, entry -> StandingsTable.Row? in
                let team: SportTeam
                if let found = entry.team {
                    team = Self.team(found, competition: competition)
                } else if let athlete = entry.athlete {
                    team = Self.athlete(athlete, id: athlete.id, competition: competition)
                } else {
                    return nil
                }
                func stat(_ types: String...) -> String? {
                    types.lazy.compactMap { type in entry.stats.elements.first { $0.type == type }?.displayValue }.first { !$0.isEmpty }
                }
                return StandingsTable.Row(
                    team: team, rank: stat("rank", "playoffseed").flatMap(Int.init) ?? index + 1,
                    played: stat("gamesplayed"),
                    // Rugby files its recent form ("LWWLW") under the same name.
                    record: stat("total").flatMap { $0.contains(where: \.isNumber) ? $0 : nil },
                    difference: stat("pointdifferential", "pointsdifference"),
                    points: competition.sport == .basketball || competition.sport == .americanFootball
                        ? stat("winpercent") : stat("championshippts", "points"))
            }
            return rows.isEmpty ? nil : StandingsTable(name: groups.count == 1 ? competition.name : group.name ?? "", rows: rows.sorted { $0.rank < $1.rank })
        }
    }

    static func recap(_ summary: ESPN.Summary, event: SportEvent) -> EventRecap {
        let homeId = event.home.map { rawId($0.team.id) }
        let moments = (summary.keyEvents?.elements ?? []).compactMap { play -> EventRecap.Moment? in
            let isRed = play.type?.type?.contains("red-card") == true
            guard play.scoringPlay == true || isRed, play.shootout != true, let id = play.id else { return nil }
            return EventRecap.Moment(id: id, kind: isRed ? .redCard : .score, clock: play.clock?.displayValue ?? "",
                                     player: play.participants?.elements.first?.athlete?.displayName,
                                     isHome: play.team?.id == homeId)
        }
        let teams = summary.boxscore?.teams?.elements ?? []
        let home = teams.first { $0.team?.id == homeId }, away = teams.first { $0.team?.id != homeId }
        func value(_ kind: EventRecap.Figure.Kind, _ team: ESPN.BoxTeam?) -> String? {
            team?.statistics?.elements.first { figureNames[$0.name ?? ""] == kind }?.displayValue
        }
        let figures = EventRecap.Figure.Kind.allCases.compactMap { kind -> EventRecap.Figure? in
            guard let home = value(kind, home), let away = value(kind, away) else { return nil }
            let unit = kind == .possession ? " %" : ""
            return EventRecap.Figure(kind: kind, home: home + unit, away: away + unit)
        }
        return EventRecap(moments: moments, figures: figures)
    }

    private static let figureNames: [String: EventRecap.Figure.Kind] = [
        "possessionPct": .possession, "totalShots": .shots, "shotsOnTarget": .shotsOnTarget, "wonCorners": .corners,
        "foulsCommitted": .fouls, "fouls": .fouls, "yellowCards": .yellowCards, "redCards": .redCards,
        "fieldGoalsMade-fieldGoalsAttempted": .fieldGoals,
        "threePointFieldGoalsMade-threePointFieldGoalsAttempted": .threePoints,
        "freeThrowsMade-freeThrowsAttempted": .freeThrows, "totalRebounds": .rebounds, "assists": .assists,
        "steals": .steals, "blocks": .blocks, "turnovers": .turnovers,
        "totalYards": .totalYards, "netPassingYards": .passingYards, "rushingYards": .rushingYards, "firstDowns": .firstDowns,
    ]

    /// "espn/soccer/": ids are unique within one of ESPN's sports.
    private static func prefix(_ competition: Competition) -> String {
        guard case .espn(let path) = competition.source else { return "espn/" }
        return "espn/\(path.prefix { $0 != "/" })/"
    }

    private static func rawId(_ id: String) -> String { String(id.split(separator: "/").last ?? "") }

    /// "2026-12-22T19:45Z", without seconds.
    static func date(_ text: String?) -> Date? {
        guard var text else { return nil }
        if text.count == 17, text.hasSuffix("Z") { text = text.dropLast() + ":00Z" }
        return try? Date(text, strategy: .iso8601)
    }
}
