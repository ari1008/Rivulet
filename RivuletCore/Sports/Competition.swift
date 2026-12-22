// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

nonisolated enum Sport: String, CaseIterable, Codable, Identifiable, Sendable {
    case football, basketball, americanFootball, rugby, handball, tennis, motorsport
    var id: Self { self }

    var title: String {
        switch self {
        case .football: String(localized: "Football")
        case .basketball: String(localized: "Basketball")
        case .americanFootball: String(localized: "American Football")
        case .rugby: String(localized: "Rugby")
        case .handball: String(localized: "Handball")
        case .tennis: String(localized: "Tennis")
        case .motorsport: String(localized: "Motorsport")
        }
    }

    var systemImage: String {
        switch self {
        case .football: "soccerball"
        case .basketball: "basketball"
        case .americanFootball: "football"
        case .rugby: "figure.rugby"
        case .handball: "figure.handball"
        case .tennis: "tennisball"
        case .motorsport: "flag.checkered"
        }
    }

    /// Accent-free words a French or English guide names the sport with.
    /// They tell two teams of one club apart: PSG plays football and handball.
    var guideWords: [String] {
        switch self {
        case .football: ["football", "foot", "soccer"]
        case .basketball: ["basket", "basketball", "basket ball"]
        case .americanFootball: ["football americain", "american football", "nfl", "ncaaf"]
        case .rugby: ["rugby"]
        case .handball: ["handball", "hand"]
        case .tennis: ["tennis"]
        case .motorsport: ["formule 1", "formula 1", "auto", "moto", "endurance"]
        }
    }
}

/// A league, cup or championship the Sport pages cover.
nonisolated struct Competition: Hashable, Identifiable, Sendable {
    /// Where its fixtures come from.
    enum Source: Hashable, Sendable {
        /// ESPN's public scoreboards, by sport and league path.
        case espn(String)
        /// EuroLeague Basketball's own API, by competition code.
        case euroLeague(String)
        /// TheSportsDB, by league id.
        case sportsDB(Int)
        /// No fixture source exists: only the airings the TV guide names.
        case guideOnly
    }

    let id: String
    let name: String
    let sport: Sport
    let source: Source
    /// Accent-free words a guide names the competition with. A race is found by these alone.
    let guideWords: [String]

    /// Whether the source tells the score while a match is on.
    var hasLiveScores: Bool {
        switch source {
        case .espn, .euroLeague: true
        case .sportsDB, .guideOnly: false
        }
    }

    static let all: [Competition] = [
        Competition(id: "ligue-1", name: "Ligue 1", sport: .football, source: .espn("soccer/fra.1"), guideWords: ["ligue 1"]),
        Competition(id: "premier-league", name: "Premier League", sport: .football, source: .espn("soccer/eng.1"), guideWords: ["premier league"]),
        Competition(id: "liga", name: "LaLiga", sport: .football, source: .espn("soccer/esp.1"), guideWords: ["liga", "laliga"]),
        Competition(id: "serie-a", name: "Serie A", sport: .football, source: .espn("soccer/ita.1"), guideWords: ["serie a"]),
        Competition(id: "bundesliga", name: "Bundesliga", sport: .football, source: .espn("soccer/ger.1"), guideWords: ["bundesliga"]),
        Competition(id: "champions-league", name: String(localized: "Champions League"), sport: .football,
                    source: .espn("soccer/uefa.champions"), guideWords: ["ligue des champions", "champions league"]),
        Competition(id: "europa-league", name: "Europa League", sport: .football, source: .espn("soccer/uefa.europa"),
                    guideWords: ["europa league", "ligue europa"]),
        Competition(id: "conference-league", name: "Conference League", sport: .football, source: .espn("soccer/uefa.europa.conf"),
                    guideWords: ["conference league", "ligue conference"]),
        Competition(id: "club-world-cup", name: String(localized: "Club World Cup"), sport: .football,
                    source: .espn("soccer/fifa.cwc"), guideWords: ["coupe du monde des clubs", "club world cup"]),
        Competition(id: "nba", name: "NBA", sport: .basketball, source: .espn("basketball/nba"), guideWords: ["nba"]),
        Competition(id: "ncaa-basketball", name: String(localized: "NCAA Basketball"), sport: .basketball,
                    source: .espn("basketball/mens-college-basketball"), guideWords: ["ncaa", "college basketball"]),
        Competition(id: "euroleague", name: "EuroLeague", sport: .basketball, source: .euroLeague("E"), guideWords: ["euroleague", "euroligue"]),
        Competition(id: "eurocup", name: "EuroCup", sport: .basketball, source: .euroLeague("U"), guideWords: ["eurocup", "eurocoupe"]),
        Competition(id: "betclic-elite", name: "Betclic Élite", sport: .basketball, source: .sportsDB(4423),
                    guideWords: ["betclic elite", "pro a"]),
        Competition(id: "nfl", name: "NFL", sport: .americanFootball, source: .espn("football/nfl"), guideWords: ["nfl"]),
        Competition(id: "ncaa-football", name: String(localized: "NCAA Football"), sport: .americanFootball,
                    source: .espn("football/college-football"), guideWords: ["ncaa", "college football"]),
        Competition(id: "top-14", name: "Top 14", sport: .rugby, source: .espn("rugby/270559"), guideWords: ["top 14"]),
        Competition(id: "champions-cup", name: "Champions Cup", sport: .rugby, source: .espn("rugby/271937"), guideWords: ["champions cup"]),
        Competition(id: "six-nations", name: String(localized: "Six Nations"), sport: .rugby, source: .espn("rugby/180659"),
                    guideWords: ["six nations", "tournoi des 6 nations", "tournoi des six nations"]),
        Competition(id: "starligue", name: "Liqui Moly Starligue", sport: .handball, source: .sportsDB(4536),
                    guideWords: ["starligue", "lidl starligue", "liqui moly starligue"]),
        Competition(id: "ehf-champions-league", name: String(localized: "EHF Champions League"), sport: .handball,
                    source: .sportsDB(4980), guideWords: ["ligue des champions", "champions league"]),
        Competition(id: "atp", name: "ATP", sport: .tennis, source: .espn("tennis/atp"), guideWords: ["atp"]),
        Competition(id: "wta", name: "WTA", sport: .tennis, source: .espn("tennis/wta"), guideWords: ["wta"]),
        Competition(id: "formula-1", name: String(localized: "Formula 1"), sport: .motorsport, source: .espn("racing/f1"),
                    guideWords: ["formule 1", "formula 1", "f1"]),
        Competition(id: "wec", name: "WEC", sport: .motorsport, source: .sportsDB(4413),
                    guideWords: ["wec", "fia wec", "endurance", "24 heures du mans", "24 hours of le mans"]),
        Competition(id: "enduro", name: "Enduro", sport: .motorsport, source: .guideOnly, guideWords: ["enduro", "endurogp"]),
    ]

    private static let byId = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    static func with(id: String) -> Competition? { byId[id] }
}
