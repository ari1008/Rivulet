// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import Observation

/// MDBList's lists, which update themselves, as shelves of titles to request. Its TMDB ids are the ones Seerr asks by.
nonisolated struct IdeaList: Identifiable, Hashable, Sendable {
    /// The path of its items, the same for MDBList's own lists and the person's.
    let path: String
    let title: String
    var id: String { path }

    /// MDBList's own lists that Seerr has no shelf for.
    static var official: [IdeaList] {
        [
            IdeaList(path: "lists/official/most-watched-week/items", title: String(localized: "Most Watched This Week")),
            IdeaList(path: "lists/official/justwatch-streaming-charts/items", title: String(localized: "Popular on Streaming")),
            IdeaList(path: "lists/official/anticipated/items", title: String(localized: "Most Anticipated")),
            IdeaList(path: "lists/recommended/rising/items", title: String(localized: "On the Rise"))
        ]
    }
}

nonisolated extension MDBListClient {
    /// The person's own lists, smart ones included.
    func ownLists() async throws -> [IdeaList] {
        struct Entry: Decodable { let id: Int; let name: String?; let items: Int? }
        return try await get([Entry].self, "lists/user").compactMap { entry in
            guard let name = entry.name, !name.isEmpty, entry.items != 0 else { return nil }
            return IdeaList(path: "lists/\(entry.id)/items", title: name)
        }
    }

    /// Movies and shows in turn, so neither hides the other at the start of the row.
    func titles(in list: IdeaList, limit: Int = 20) async throws -> [SeerrTitle] {
        let found = try await get(Items.self, list.path, ["limit": "\(limit)"])
        let movies = (found.movies ?? []).compactMap { $0.title(.movie) }
        let shows = (found.shows ?? []).compactMap { $0.title(.tv) }
        var seen = Set<SeerrTitle.ID>()
        return (0..<max(movies.count, shows.count))
            .flatMap { index in [movies, shows].compactMap { $0.indices.contains(index) ? $0[index] : nil } }
            .filter { seen.insert($0.id).inserted }
    }

    private struct Items: Decodable {
        let movies: [Item]?
        let shows: [Item]?
    }

    private struct Item: Decodable {
        struct IDs: Decodable { let tmdb: Int? }
        let id: Int?
        let title: String?
        let releaseYear: Int?
        let ids: IDs?

        enum CodingKeys: String, CodingKey { case id, title, ids, releaseYear = "release_year" }

        func title(_ type: SeerrMediaType) -> SeerrTitle? {
            guard let tmdb = ids?.tmdb ?? id, let title, !title.isEmpty else { return nil }
            return SeerrTitle(id: .init(type: type, tmdbID: tmdb), title: title, year: releaseYear)
        }
    }
}

/// The shelves of ideas on the Requests page. Kept for hours: a free MDBList key has a daily allowance.
@Observable @MainActor
final class RequestIdeas {
    struct Row: Identifiable {
        let list: IdeaList
        let titles: [SeerrTitle]
        var id: String { list.id }
    }

    static let shared = RequestIdeas()
    private static let lifetime: TimeInterval = 6 * 3600
    private static let maxOwnLists = 10

    private(set) var rows: [Row] = []
    private(set) var failure: MDBListError?
    @ObservationIgnored private var loaded: (key: String, at: Date)?

    /// `client` nil, with no key saved, empties the shelves.
    func load(_ client: MDBListClient?, now: Date = .now) async {
        guard let client else {
            (rows, failure, loaded) = ([], nil, nil)
            return
        }
        if let loaded, loaded.key == client.apiKey, now.timeIntervalSince(loaded.at) < Self.lifetime { return }
        do {
            let lists = try await client.ownLists().prefix(Self.maxOwnLists) + IdeaList.official
            var found: [Int: Row] = [:]
            await withTaskGroup(of: (Int, Row?).self) { group in
                for (index, list) in lists.enumerated() {
                    // A list that fails is left out; the others still show.
                    group.addTask { (index, (try? await client.titles(in: list)).map { Row(list: list, titles: $0) }) }
                }
                for await (index, row) in group { found[index] = row }
            }
            guard !Task.isCancelled else { return }
            rows = found.sorted { $0.key < $1.key }.map(\.value).filter { !$0.titles.isEmpty }
            failure = nil
            if !rows.isEmpty { loaded = (client.apiKey, now) }
        } catch {
            if !isCancellationError(error) { failure = error as? MDBListError ?? .unreachable }
        }
    }
}
