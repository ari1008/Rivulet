// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// A ceremony whose winning films make a collection. No server lists awards.
nonisolated enum FilmAward: String, CaseIterable, Sendable {
    case oscar, cesar, cannes

    /// The same in every language.
    var name: String {
        switch self {
        case .oscar: "Oscars"
        case .cesar: "César"
        case .cannes: "Cannes"
        }
    }
}

/// The films that won, by external id. `FilmAwards.json` holds them, written from Wikidata by
/// `Scripts/film-awards.py`: a ceremony shows up once the script has run after it.
nonisolated struct FilmAwards: Sendable {
    struct Winners: Decodable, Sendable {
        let imdb: Set<String>
        let tmdb: Set<String>
    }

    var winners: [FilmAward: Winners] = [:]

    init(winners: [FilmAward: Winners]) { self.winners = winners }

    init(json: Data) throws {
        let byName = try JSONDecoder().decode([String: Winners].self, from: json)
        for award in FilmAward.allCases { winners[award] = byName[award.rawValue] }
    }

    static let bundled: FilmAwards = Bundle.main.url(forResource: "FilmAwards", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }
        .flatMap { try? FilmAwards(json: $0) } ?? FilmAwards(winners: [:])

    func won(_ award: FilmAward, _ item: MediaItem) -> Bool {
        // A show and a film can share a TMDB number.
        guard item.kind == .movie, let ids = item.externalIDs, let winners = winners[award] else { return false }
        return ids["imdb"].map(winners.imdb.contains) ?? false || ids["tmdb"].map(winners.tmdb.contains) ?? false
    }
}
