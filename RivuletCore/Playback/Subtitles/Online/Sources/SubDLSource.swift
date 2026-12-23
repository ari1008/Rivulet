// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// https://subdl.com/api-doc
nonisolated struct SubDLSource: SubtitleSource {
    let kind = SubtitleSourceKind.subdl
    let key: String
    var http = SubtitleHTTP()

    private static let api = "https://api.subdl.com/api/v1"

    func search(_ query: SubtitleQuery) async throws -> [OnlineSubtitle] {
        let url = SubtitleHTTP.url("\(Self.api)/subtitles", [("api_key", key)] + Self.parameters(for: query))
        let answer: Answer
        do {
            answer = try await http.json(Answer.self, URLRequest(url: url))
        } catch SubtitleSourceError.server(404) {
            return []
        }
        // A title it doesn't know is an error with a 200.
        return (answer.subtitles?.items ?? []).flatMap { $0.subtitles(for: query.title.episode) }
    }

    func download(_ subtitle: OnlineSubtitle) async throws -> Data {
        // The id is the path the search gave. Joined to the host, it can't lead anywhere else.
        guard subtitle.fileID.hasPrefix("/"), let url = URL(string: "https://dl.subdl.com" + subtitle.fileID),
              url.host() == "dl.subdl.com" else { throw SubtitleSourceError.unreadable }
        return try await http.data(URLRequest(url: url))
    }

    func checkAccount() async throws {
        var request = URLRequest(url: SubtitleHTTP.url("\(Self.api)/me"))
        request.setValue(key, forHTTPHeaderField: "X-API-Key")
        _ = try await http.data(request)
    }

    static func parameters(for query: SubtitleQuery) -> [(String, String?)] {
        let ids = query.title.ids
        let episode = query.title.episode
        let known = ids.imdb != nil || ids.tmdb != nil
        return [
            ("type", episode == nil ? "movie" : "tv"),
            ("imdb_id", ids.imdb),
            ("tmdb_id", ids.imdb == nil ? ids.tmdb.map(String.init) : nil),
            ("film_name", known ? nil : query.title.title),
            ("year", known ? nil : query.title.year.map(String.init)),
            ("season_number", episode.map { String($0.season) }),
            ("episode_number", episode.map { String($0.number) }),
            ("languages", query.languages.map { $0.uppercased() }.joined(separator: ",")),
            ("subs_per_page", "30"), ("releases", "1"), ("unpack", "1"),
            ("client", "custom_integration"),
        ]
    }

    private struct Answer: Decodable {
        let subtitles: Readable<Entry>?
    }

    private struct Entry: Decodable {
        struct File: Decodable {
            let name: String?
            let release_name: String?
            let season: Int?
            let episode: Int?
            let language: String?
            let hi: Bool?
            let url: String?
        }
        let release_name: String?
        let name: String?
        let language: String?
        let lang: String?
        let url: String?
        let hi: Bool?
        let releases: [String]?
        let season: Int?
        let episode: Int?
        let full_season: Bool?
        let fps: LooseNumber?
        let unpack_files: [File]?

        /// The zip's own files when it lists them, else the zip.
        func subtitles(for episode: TrackedTitle.Episode?) -> [OnlineSubtitle] {
            // When it lacks the episode, it answers with the rest of the show.
            if let episode {
                if let season, season > 0, season != episode.season { return [] }
                if full_season != true, let number = self.episode, number > 0, number != episode.number { return [] }
            }
            let names = ([release_name].compactMap { $0 } + (releases ?? [])).filter { !$0.isEmpty }
            func subtitle(_ path: String, _ code: String?, _ hearing: Bool?, _ names: [String]) -> OnlineSubtitle? {
                guard let language = SubtitleLanguageName.alpha2(code ?? language ?? lang) else { return nil }
                return OnlineSubtitle(source: .subdl, fileID: path, language: language, releases: names,
                                      isHearingImpaired: hearing ?? hi ?? false, framesPerSecond: fps?.value)
            }
            let files = (unpack_files ?? []).filter { file in
                guard let episode else { return true }
                return file.episode == nil || file.episode == episode.number && (file.season ?? episode.season) == episode.season
            }
            // It lists its episodes, and this one isn't there.
            if files.isEmpty, unpack_files?.isEmpty == false { return [] }
            // One file is the subtitle itself. Several are a pack, whose right file is found once it is open.
            if files.count == 1, let file = files.first, let path = file.url,
               let single = subtitle(path, file.language, file.hi, [file.release_name, file.name].compactMap { $0 } + names) {
                return [single]
            }
            return [url.flatMap { subtitle($0, nil, nil, names.isEmpty ? [name].compactMap { $0 } : names) }].compactMap { $0 }
        }
    }
}
