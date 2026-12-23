// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// TV episodes only, with no account: https://docs.subvault.tv
nonisolated struct SubvaultSource: SubtitleSource {
    let kind = SubtitleSourceKind.subvault
    var http = SubtitleHTTP()

    private static let api = "https://api.subvault.tv"

    func search(_ query: SubtitleQuery) async throws -> [OnlineSubtitle] {
        guard let episode = query.title.episode, let show = try await show(for: query.title) else { return [] }
        return try await withThrowingTaskGroup(of: [OnlineSubtitle].self) { group in
            for language in query.languages {
                group.addTask {
                    let answer = try await find(Found.self, ["subtitles", "get", show, String(episode.season), String(episode.number), language])
                    return (answer?.matchingSubtitles?.items ?? []).filter(\.completed).map { $0.subtitle(language) }
                }
            }
            return try await group.reduce(into: []) { $0 += $1 }
        }
    }

    func download(_ subtitle: OnlineSubtitle) async throws -> Data {
        try await http.data(URLRequest(url: Self.url(["subtitles", "download", subtitle.fileID])))
    }

    private func show(for title: TrackedTitle) async throws -> String? {
        if let id = title.ids.tvdb, let show = try await find(Shows.self, ["shows", "external", "tvdb", String(id)])?.shows?.first {
            return show.id
        }
        guard title.title.count >= 3 else { return nil }
        let shows = try await find(Shows.self, ["shows", "search", title.title])?.shows ?? []
        // By name, only the very same name will do: the search also lists what merely contains it.
        return shows.first { $0.tmdbId != nil && $0.tmdbId == title.ids.tmdb }?.id
            ?? shows.first { $0.name.compare(title.title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }?.id
    }

    /// Nil when the service doesn't have it (404), or is still fetching it (423).
    private func find<Answer: Decodable>(_ type: Answer.Type, _ path: [String]) async throws -> Answer? {
        do {
            return try await http.json(type, URLRequest(url: Self.url(path)))
        } catch SubtitleSourceError.server(404), SubtitleSourceError.server(423) {
            return nil
        }
    }

    private static func url(_ path: [String]) -> URL {
        path.reduce(URL(string: api)!) { $0.appending(component: $1) }
    }

    private struct Shows: Decodable {
        struct Show: Decodable {
            let id: String
            let name: String
            let tmdbId: Int?
        }
        let shows: [Show]?
    }

    private struct Found: Decodable {
        struct Entry: Decodable {
            let subtitleId: String
            let version: String
            let completed: Bool
            let hearingImpaired: Bool
            let downloadCount: Int
            let release: String?

            func subtitle(_ language: String) -> OnlineSubtitle {
                // One text can name several releases: "WEBRip-ION10, WEB-AFG".
                let releases = (release ?? version).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                return OnlineSubtitle(source: .subvault, fileID: subtitleId, language: language, releases: releases.filter { !$0.isEmpty },
                               isHearingImpaired: hearingImpaired, downloads: downloadCount)
            }
        }
        let matchingSubtitles: Readable<Entry>?
    }
}
