// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// https://subsource.net/api-docs
nonisolated struct SubSourceSource: SubtitleSource {
    let kind = SubtitleSourceKind.subSource
    let key: String
    var http = SubtitleHTTP()

    private static let api = "https://api.subsource.net/api/v1"

    func search(_ query: SubtitleQuery) async throws -> [OnlineSubtitle] {
        guard let movie = try await movie(for: query) else { return [] }
        return try await withThrowingTaskGroup(of: [OnlineSubtitle].self) { group in
            for language in query.languages {
                group.addTask { try await subtitles(of: movie, language) }
            }
            return try await group.reduce(into: []) { $0 += $1 }
        }
    }

    func download(_ subtitle: OnlineSubtitle) async throws -> Data {
        guard let id = Int(subtitle.fileID) else { throw SubtitleSourceError.unreadable }
        return try await http.data(request("subtitles/\(id)/download"))
    }

    func checkAccount() async throws {
        _ = try await http.data(request("movies/search", [("searchType", "imdb"), ("imdb", "tt0133093")]))
    }

    /// Its own id for the movie, or for the season: each season is an entry of its own.
    private func movie(for query: SubtitleQuery) async throws -> Int? {
        let season = query.title.episode?.season
        let search: [(String, String?)] = query.title.ids.imdb.map { [("searchType", "imdb"), ("imdb", $0)] }
            ?? [("searchType", "text"), ("q", query.title.title), ("year", query.title.year.map(String.init))]
        let found: [Movie]
        do {
            found = try await http.json(Answer<Movie>.self, request("movies/search", search + [("season", season.map(String.init))])).data.items
        } catch SubtitleSourceError.server(404) {
            return nil
        }
        return (found.first { season == nil || $0.season == season } ?? (season == nil ? found.first : nil))?.movieId
    }

    private func subtitles(of movie: Int, _ language: String) async throws -> [OnlineSubtitle] {
        guard let name = SubtitleLanguageName.english(language) else { return [] }
        do {
            return try await http.json(Answer<Entry>.self, request("subtitles", [
                ("movieId", String(movie)), ("language", name), ("limit", "100"), ("sort", "popular"),
            ])).data.items.map { $0.subtitle(language) }
        } catch SubtitleSourceError.server(404) {
            return []
        }
    }

    private func request(_ path: String, _ parameters: [(String, String?)] = []) -> URLRequest {
        var request = URLRequest(url: SubtitleHTTP.url("\(Self.api)/\(path)", parameters))
        request.setValue(key, forHTTPHeaderField: "X-API-Key")
        return request
    }

    private struct Answer<Item: Decodable>: Decodable { let data: Readable<Item> }

    private struct Movie: Decodable {
        let movieId: Int
        let season: Int?
    }

    private struct Entry: Decodable {
        let subtitleId: Int
        let releaseInfo: [String]?
        let hearingImpaired: Bool?
        let foreignParts: Bool?
        let framerate: LooseNumber?
        let downloads: Int?

        func subtitle(_ language: String) -> OnlineSubtitle {
            OnlineSubtitle(source: .subSource, fileID: String(subtitleId), language: language,
                           releases: (releaseInfo ?? []).filter { !$0.isEmpty },
                           isHearingImpaired: hearingImpaired == true, isForced: foreignParts == true,
                           downloads: downloads ?? 0, framesPerSecond: framerate?.value)
        }
    }
}
