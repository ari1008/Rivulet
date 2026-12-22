// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// One server's titles, ready to search without asking it.
nonisolated struct CatalogIndex: Sendable {
    private struct Person: Sendable {
        let person: MediaPerson
        let titles: Int
    }

    private struct Genre: Sendable {
        let name: String
        /// Newest first.
        let documents: [Int]
    }

    private enum Field {
        static let title: UInt8 = 0
        static let person: UInt8 = 1
    }

    /// Under this, a query would match half the library through its cast.
    private static let shortestPersonQuery = 3
    /// Most titles of one kind an answer holds.
    static let titleLimit = 40

    private let titleIndex: FuzzyIndex
    private let people: [Person]
    private let peopleIndex: FuzzyIndex
    private let genres: [Genre]
    private let genreIndex: FuzzyIndex

    init(_ entries: [CatalogEntry]) {
        titleIndex = FuzzyIndex(entries.map { entry in
            [FuzzyIndex.Text(value: entry.item.title, field: Field.title)]
                + entry.credits.map { FuzzyIndex.Text(value: $0.name, field: Field.person) }
        })
        people = Self.people(entries)
        peopleIndex = FuzzyIndex(people.map { [FuzzyIndex.Text(value: $0.person.name, field: 0)] })
        genres = Self.genres(entries)
        genreIndex = FuzzyIndex(genres.map { [FuzzyIndex.Text(value: $0.name, field: 0)] })
    }

    /// `entries` are the ones the index was built from, in the same order; their items may be newer.
    func search(_ query: String, in entries: [CatalogEntry]) -> SearchHits {
        SearchHits(titles: titles(query, in: entries), people: people(query), shelves: shelves(query, in: entries))
    }

    /// Fewest typos first, then titles before cast, then the better title match, then the newest.
    private func titles(_ query: String, in entries: [CatalogEntry]) -> [MediaItem] {
        let maxField = FuzzyIndex.normalized(query).count < Self.shortestPersonQuery ? Field.title : Field.person
        let ranked = titleIndex.matches(query, maxField: maxField).map { match in
            (match: match, rank: SearchRank.of(entries[match.document].item.title, query: query),
             year: entries[match.document].item.year ?? 0)
        }.sorted { a, b in
            if a.match.typos != b.match.typos { return a.match.typos < b.match.typos }
            if a.match.field != b.match.field { return a.match.field < b.match.field }
            if a.rank != b.rank { return a.rank > b.rank }
            return (b.year, a.match.document) < (a.year, b.match.document)
        }
        var kept: [MediaKind: Int] = [:]
        return ranked.map { entries[$0.match.document].item }.filter { item in
            kept[item.kind, default: 0] += 1
            return kept[item.kind, default: 0] <= Self.titleLimit
        }
    }

    /// Fewest typos first, then whoever has the most titles.
    private func people(_ query: String) -> [MediaPerson] {
        guard FuzzyIndex.normalized(query).count >= Self.shortestPersonQuery else { return [] }
        return peopleIndex.matches(query).sorted { a, b in
            if a.typos != b.typos { return a.typos < b.typos }
            return (people[b.document].titles, a.document) < (people[a.document].titles, b.document)
        }.prefix(SearchHits.peopleLimit).map { people[$0.document].person }
    }

    private func shelves(_ query: String, in entries: [CatalogEntry]) -> [SearchShelf] {
        guard FuzzyIndex.normalized(query).count >= Self.shortestPersonQuery else { return [] }
        return genreIndex.matches(query).sorted { ($0.typos, $0.document) < ($1.typos, $1.document) }
            .prefix(SearchHits.genreLimit).map { match in
                let genre = genres[match.document]
                return SearchShelf(kind: .genre, name: genre.name,
                                   items: genre.documents.prefix(SearchHits.shelfItemLimit).map { entries[$0].item })
            }
    }

    /// Everyone credited, once each, with a photo when any of their credits has one.
    private static func people(_ entries: [CatalogEntry]) -> [Person] {
        var order: [String] = []
        var credits: [String: (credit: CatalogCredit, providerID: String, titles: Set<Int>)] = [:]
        for (document, entry) in entries.enumerated() {
            for credit in entry.credits {
                if var known = credits[credit.id] {
                    known.titles.insert(document)
                    if known.credit.imageURL == nil, credit.imageURL != nil { known.credit = credit }
                    credits[credit.id] = known
                } else {
                    order.append(credit.id)
                    credits[credit.id] = (credit, entry.item.ref.providerID, [document])
                }
            }
        }
        return order.compactMap { credits[$0] }.map {
            Person(person: $0.credit.person(providerID: $0.providerID), titles: $0.titles.count)
        }
    }

    private static func genres(_ entries: [CatalogEntry]) -> [Genre] {
        var documents: [String: [Int]] = [:]
        for (document, entry) in entries.enumerated() {
            for name in Set(entry.item.genres ?? []) { documents[name, default: []].append(document) }
        }
        return documents.keys.sorted().map { name in
            Genre(name: name, documents: documents[name, default: []].sorted {
                (entries[$1].item.year ?? 0, $0) < (entries[$0].item.year ?? 0, $1)
            })
        }
    }
}
