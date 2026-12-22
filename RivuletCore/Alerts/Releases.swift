// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// A liked film or show, as far as looking for its sequel goes.
nonisolated struct LikedTitle: Hashable, Sendable {
    enum Kind: Hashable, Sendable { case movie, show }
    let kind: Kind
    let title: String
    let imdbId: String

    init(kind: Kind, title: String, imdbId: String) {
        self.kind = kind
        self.title = title
        self.imdbId = imdbId
    }

    /// Nil without an IMDb id, the one name every catalog shares.
    init?(_ item: MediaItem) {
        guard item.kind == .movie || item.kind == .show,
              let id = item.externalIDs?["imdb"], id.wholeMatch(of: /tt\d+/) != nil else { return nil }
        self.init(kind: item.kind == .movie ? .movie : .show, title: item.title, imdbId: id)
    }
}

/// A next season or a sequel, dated or only announced.
nonisolated struct Release: Hashable, Codable, Identifiable, Sendable {
    /// The liked title and what follows it: "tt11280740/season/3".
    let id: String
    /// "Severance, season 3", "Dune: Part Two".
    let title: String
    let likedTitle: String
    let date: Date?
}

/// Finds what follows a liked title.
nonisolated protocol ReleaseSource: Sendable {
    func releases(following title: LikedTitle) async throws -> [Release]
}

/// Seasons from TVmaze, sequels from Wikidata. Both are public and need no key.
nonisolated struct PublicReleaseSource: ReleaseSource {
    var http = SportsHTTP.shared
    private static let day: TimeInterval = 86_400

    func releases(following title: LikedTitle) async throws -> [Release] {
        switch title.kind {
        case .show: try await seasons(of: title)
        case .movie: try await sequels(of: title)
        }
    }

    // MARK: Seasons

    struct Show: Decodable, Sendable { let id: Int }
    struct Season: Decodable, Sendable { let number: Int?; let premiereDate: String? }

    private func seasons(of title: LikedTitle) async throws -> [Release] {
        let site = "https://api.tvmaze.com"
        let show = try await http.json(Show.self, from: URL(string: "\(site)/lookup/shows?imdb=\(title.imdbId)")!, maxAge: 7 * Self.day, spacing: 0.6)
        let seasons = try await http.json([Season].self, from: URL(string: "\(site)/shows/\(show.id)/seasons")!, maxAge: Self.day / 2, spacing: 0.6)
        return Self.releases(seasons, of: title)
    }

    /// The latest season; the first one is the show itself.
    static func releases(_ seasons: [Season], of title: LikedTitle) -> [Release] {
        guard let last = seasons.max(by: { ($0.number ?? 0) < ($1.number ?? 0) }), let number = last.number, number > 1 else { return [] }
        return [Release(id: "\(title.imdbId)/season/\(number)", title: String(localized: "\(title.title), season \(number)"),
                        likedTitle: title.title, date: last.premiereDate.flatMap(date))]
    }

    // MARK: Sequels

    struct Answer: Decodable, Sendable {
        struct Results: Decodable, Sendable { let bindings: [Row] }
        struct Value: Decodable, Sendable { let value: String }
        struct Row: Decodable, Sendable { let next: Value; let nextLabel: Value?; let date: Value? }
        let results: Results
    }

    private func sequels(of title: LikedTitle) async throws -> [Release] {
        // "mul" holds the names that are the same in every language.
        // Wikidata links films as "followed by", or by their place in a series, from either side.
        let query = """
            SELECT ?next ?nextLabel (MIN(?day) AS ?date) WHERE { ?film wdt:P345 "\(title.imdbId)". \
            { ?film wdt:P156 ?next } UNION { ?next wdt:P155 ?film } UNION { ?film p:P179/pq:P156 ?next } UNION { ?next p:P179/pq:P155 ?film } \
            ?next wdt:P31/wdt:P279* wd:Q11424. OPTIONAL { ?next wdt:P577 ?day } \
            SERVICE wikibase:label { bd:serviceParam wikibase:language "\(Locale.current.language.languageCode?.identifier ?? "en"),en,mul". } } \
            GROUP BY ?next ?nextLabel
            """
        var components = URLComponents(string: "https://query.wikidata.org/sparql")!
        components.queryItems = [URLQueryItem(name: "format", value: "json"), URLQueryItem(name: "query", value: query)]
        let answer = try await http.json(Answer.self, from: components.url!, maxAge: 3 * Self.day, spacing: 1)
        return Self.releases(answer, of: title)
    }

    static func releases(_ answer: Answer, of title: LikedTitle) -> [Release] {
        answer.results.bindings.compactMap { row in
            // Without a name in either language the label is the entry's number.
            guard let name = row.nextLabel?.value, name.wholeMatch(of: /Q\d+/) == nil,
                  let entry = row.next.value.split(separator: "/").last else { return nil }
            return Release(id: "\(title.imdbId)/sequel/\(entry)", title: name, likedTitle: title.title,
                           date: row.date.flatMap { date(String($0.value.prefix(10))) })
        }
    }

    private static func date(_ day: String) -> Date? {
        try? Date(day, strategy: Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
    }
}
