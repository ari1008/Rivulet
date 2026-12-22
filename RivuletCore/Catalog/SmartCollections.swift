// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Titles that belong together, found on the device from what the servers say about each one.
nonisolated struct SmartCollection: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case platform(StreamingPlatform)
        case genre(String)
        case decade(Int)
    }

    let kind: Kind
    /// Newest first.
    let items: [MediaItem]

    var id: Kind { kind }

    var title: String {
        switch kind {
        case .platform(let platform): platform.name
        case .genre(let name): name
        case .decade(let year): LibraryFilter.decadeTitle(year)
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

    var isEmpty: Bool {
        platforms.isEmpty && directors.isEmpty && writers.isEmpty && actors.isEmpty && genres.isEmpty && decades.isEmpty
    }

    /// Fewer titles than this is a coincidence, not a collection.
    private static let minimumTitles = 2
    /// Supporting actors turn up twice in any library.
    private static let minimumActorTitles = 3
    /// People listed per job, those with the most titles.
    static let peopleLimit = 60

    init() {}

    func collection(_ kind: SmartCollection.Kind) -> SmartCollection? {
        (platforms + genres + decades).first { $0.kind == kind }
    }

    /// `streaming` is the guide's answer, by `StreamingGuide.Title.key`.
    init(_ entries: [CatalogEntry], streaming: [String: Set<StreamingPlatform>] = [:]) {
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
        genres = Self.grouped(newestFirst) { $0.genres ?? [] }
            .map { SmartCollection(kind: .genre($0.key), items: $0.value) }
            .sorted { ($1.items.count, $0.title) < ($0.items.count, $1.title) }
        decades = Self.grouped(newestFirst) { item in item.year.flatMap { $0 > 0 ? [$0 / 10 * 10] : nil } ?? [] }
            .sorted { $0.key > $1.key }
            .map { SmartCollection(kind: .decade($0.key), items: $0.value) }
        directors = Self.people(entries, job: .director, minimum: Self.minimumTitles)
        writers = Self.people(entries, job: .writer, minimum: Self.minimumTitles)
        actors = Self.people(entries, job: .actor, minimum: Self.minimumActorTitles)
    }

    private static func grouped<Key: Hashable>(_ entries: [CatalogEntry], by keys: (MediaItem) -> [Key]) -> [Key: [MediaItem]] {
        var groups: [Key: [MediaItem]] = [:]
        for entry in entries {
            for key in Set(keys(entry.item)) { groups[key, default: []].append(entry.item) }
        }
        return groups.filter { $0.value.count >= minimumTitles }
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
