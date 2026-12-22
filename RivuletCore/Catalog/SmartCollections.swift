// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Titles that belong together, found on the device from what the servers say about each one.
nonisolated struct SmartCollection: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case platform(StreamingPlatform)
        case genre(String)
        case decade(Int)
        case award(FilmAward)
        case mood(Mood)
        case studio(String)
        /// A region code.
        case country(String)
    }

    let kind: Kind
    /// Newest first.
    let items: [MediaItem]
    /// The title whose art stands for the collection; nil when none has any.
    var cover: MediaItem?

    var id: Kind { kind }

    var title: String {
        switch kind {
        case .platform(let platform): platform.name
        case .genre(let name): name
        case .decade(let year): LibraryFilter.decadeTitle(year)
        case .award(let award): award.name
        case .mood(let mood): mood.title
        case .studio(let name): name
        case .country(let code): CountryName.title(code)
        }
    }
}

/// Everything one person made or played in, on the servers.
nonisolated struct PersonCollection: Identifiable, Hashable, Sendable {
    let person: MediaPerson
    let titleCount: Int

    /// Two servers can number their people alike.
    var id: String { "\(person.providerID ?? "")|\(person.id)" }
}

/// Every collection the libraries' titles make.
nonisolated struct SmartCollections: Sendable {
    var platforms: [SmartCollection] = []
    var directors: [PersonCollection] = []
    var writers: [PersonCollection] = []
    var actors: [PersonCollection] = []
    var genres: [SmartCollection] = []
    var decades: [SmartCollection] = []
    var awards: [SmartCollection] = []
    var moods: [SmartCollection] = []
    var studios: [SmartCollection] = []
    var countries: [SmartCollection] = []

    var isEmpty: Bool {
        all.isEmpty && directors.isEmpty && writers.isEmpty && actors.isEmpty
    }

    private var all: [SmartCollection] { platforms + genres + decades + awards + moods + studios + countries }

    /// Fewer titles than this is a coincidence, not a collection.
    private static let minimumTitles = 2
    /// Supporting actors turn up twice in any library.
    private static let minimumActorTitles = 3
    /// People listed per job, those with the most titles.
    static let peopleLimit = 60
    /// Studios listed, those with the most titles: every co-producer counts as one.
    static let studioLimit = 40

    init() {}

    func collection(_ kind: SmartCollection.Kind) -> SmartCollection? {
        all.first { $0.kind == kind }
    }

    /// `streaming` is the guide's answer, by `StreamingGuide.Title.key`.
    init(_ entries: [CatalogEntry], streaming: [String: Set<StreamingPlatform>] = [:], awards winners: FilmAwards = .bundled) {
        // A title on two servers is listed once, from the first.
        let listed = Set(HomeHero.deduplicated(entries.map(\.item)).map(\.ref))
        let newestFirst = entries.filter { listed.contains($0.item.ref) }.sorted { ($1.item.year ?? 0, $0.item.title) < ($0.item.year ?? 0, $1.item.title) }
        platforms = StreamingPlatform.allCases.compactMap { platform in
            let items = newestFirst.filter { entry in
                guard let title = StreamingGuide.Title(entry.item), let known = streaming[title.key] else { return platform.made(entry) }
                return known.contains(platform)
            }.map(\.item)
            return items.isEmpty ? nil : SmartCollection(kind: .platform(platform), items: items)
        }
        awards = FilmAward.allCases.compactMap { award in
            let items = newestFirst.map(\.item).filter { winners.won(award, $0) }
            return items.isEmpty ? nil : SmartCollection(kind: .award(award), items: items)
        }
        let byMood = Self.grouped(newestFirst) { entry in
            let genres = Mood.Genre.named(entry.item.genres ?? [])
            return Mood.allCases.filter { $0.suits(genres) }
        }
        moods = Mood.allCases.compactMap { mood in byMood[mood].map { SmartCollection(kind: .mood(mood), items: $0) } }
        genres = Self.largestFirst(Self.grouped(newestFirst) { $0.item.genres ?? [] }) { .genre($0) }
        studios = Array(Self.largestFirst(Self.grouped(newestFirst, by: \.studios)) { .studio($0) }.prefix(Self.studioLimit))
        countries = Self.largestFirst(Self.grouped(newestFirst, by: \.countries)) { .country($0) }
        decades = Self.grouped(newestFirst) { entry in entry.item.year.flatMap { $0 > 0 ? [$0 / 10 * 10] : nil } ?? [] }
            .sorted { $0.key > $1.key }
            .map { SmartCollection(kind: .decade($0.key), items: $0.value) }
        directors = Self.people(entries, job: .director, minimum: Self.minimumTitles)
        writers = Self.people(entries, job: .writer, minimum: Self.minimumTitles)
        actors = Self.people(entries, job: .actor, minimum: Self.minimumActorTitles)
        pickCovers()
    }

    /// A new film tops its service, genre, country and decade at once: each card takes the newest
    /// title the fewest others show, in the order the page lists them. Wide art first, else a poster.
    private mutating func pickCovers() {
        var uses: [MediaItemRef: Int] = [:]
        func covered(_ collections: [SmartCollection]) -> [SmartCollection] {
            collections.map { collection in
                let wide = collection.items.filter { $0.artwork.backdrop != nil }
                let pictured = wide.isEmpty ? collection.items.filter { $0.artwork.poster != nil } : wide
                guard let cover = pictured.min(by: { uses[$0.ref, default: 0] < uses[$1.ref, default: 0] }) else { return collection }
                uses[cover.ref, default: 0] += 1
                var collection = collection
                collection.cover = cover
                return collection
            }
        }
        platforms = covered(platforms)
        moods = covered(moods)
        awards = covered(awards)
        studios = covered(studios)
        genres = covered(genres)
        countries = covered(countries)
        decades = covered(decades)
    }

    private static func grouped<Key: Hashable>(_ entries: [CatalogEntry], by keys: (CatalogEntry) -> [Key]) -> [Key: [MediaItem]] {
        var groups: [Key: [MediaItem]] = [:]
        for entry in entries {
            for key in Set(keys(entry)) { groups[key, default: []].append(entry.item) }
        }
        return groups.filter { $0.value.count >= minimumTitles }
    }

    private static func largestFirst(_ groups: [String: [MediaItem]], kind: (String) -> SmartCollection.Kind) -> [SmartCollection] {
        groups.map { SmartCollection(kind: kind($0.key), items: $0.value) }
            .sorted { ($1.items.count, $0.title) < ($0.items.count, $1.title) }
    }

    /// Those with at least `minimum` titles on one server, most titles first. A person opens on
    /// their server, so two servers' copies stay two people.
    private static func people(_ entries: [CatalogEntry], job: CatalogCredit.Job, minimum: Int) -> [PersonCollection] {
        struct Key: Hashable { let providerID: String, id: String }
        var found: [Key: (credit: CatalogCredit, titles: Set<MediaItemRef>)] = [:]
        for entry in entries {
            for credit in entry.credits where credit.job == job {
                let key = Key(providerID: entry.item.ref.providerID, id: credit.id)
                var known = found[key] ?? (credit, [])
                known.titles.insert(entry.item.ref)
                if known.credit.imageURL == nil { known.credit = credit }
                found[key] = known
            }
        }
        return found.filter { $0.value.titles.count >= minimum }
            .map { PersonCollection(person: $0.value.credit.person(providerID: $0.key.providerID), titleCount: $0.value.titles.count) }
            .sorted { ($1.titleCount, $0.person.name, $0.person.id) < ($0.titleCount, $1.person.name, $1.person.id) }
            .prefix(peopleLimit).map(\.self)
    }
}
