// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import Synchronization

/// The key naming this app to OpenSubtitles, which wants one per app and never asks a person to type it.
/// It comes from the gitignored `RivuletCore/Config/OpenSubtitlesKey.txt`; a build without it goes without this source.
nonisolated enum OpenSubtitlesKey {
    static let bundled: String? = Bundle.main.url(forResource: "OpenSubtitlesKey", withExtension: "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .flatMap { $0.isEmpty ? nil : $0 }
}

/// https://opensubtitles.stoplight.io/docs/opensubtitles-api
nonisolated struct OpenSubtitlesSource: SubtitleSource {
    let kind = SubtitleSourceKind.openSubtitles
    let appKey: String
    let login: SubtitleLogin
    var http = SubtitleHTTP()
    /// Shared, as signing in is limited to a few times an hour.
    var tokens: OpenSubtitlesTokens = .shared

    private static let host = "api.opensubtitles.com"

    func search(_ query: SubtitleQuery) async throws -> [OnlineSubtitle] {
        let answer = try await http.json(SearchAnswer.self, request(Self.host, "subtitles", Self.parameters(for: query)))
        return answer.data.items.compactMap(\.attributes.subtitle)
    }

    func download(_ subtitle: OnlineSubtitle) async throws -> Data {
        guard let file = Int(subtitle.fileID) else { throw SubtitleSourceError.unreadable }
        let session = try await signedIn()
        let link: Link
        do {
            link = try await self.link(to: file, session)
        } catch SubtitleSourceError.wrongAccount {
            // A token lasts a day: once more with a new one.
            tokens.forget(login)
            link = try await self.link(to: file, signedIn())
        }
        guard let url = URL(string: link.link), url.scheme == "https" else { throw SubtitleSourceError.unreadable }
        return try await http.data(URLRequest(url: url))
    }

    /// Signs in, which is also how an account is checked before it is saved.
    @discardableResult
    func signedIn() async throws -> OpenSubtitlesTokens.Session {
        if let session = tokens.session(for: login) { return session }
        var request = request(Self.host, "login")
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(["username": login.name, "password": login.secret])
        let answer = try await http.json(LoginAnswer.self, request)
        // A paid account gets a server of its own.
        let host = answer.base_url.flatMap { $0.hasSuffix(".opensubtitles.com") ? $0 : nil } ?? Self.host
        let session = OpenSubtitlesTokens.Session(token: answer.token, host: host, at: .now)
        tokens.keep(session, for: login)
        return session
    }

    /// In alphabetical order and lowercase, or the service answers with a redirect.
    static func parameters(for query: SubtitleQuery) -> [(String, String?)] {
        let ids = query.title.ids
        var values: [String: String] = ["languages": query.languages.sorted().joined(separator: ",")]
        values["moviehash"] = query.fileHash
        func imdb(_ id: String?) -> String? { id.flatMap { Int($0.dropFirst(2)) }.map(String.init) }
        if let episode = query.title.episode {
            if let id = imdb(ids.imdb) { values["parent_imdb_id"] = id }
            else if let id = ids.tmdb { values["parent_tmdb_id"] = String(id) }
            else if let id = imdb(episode.ids.imdb) { values["imdb_id"] = id }
            else if let id = episode.ids.tmdb { values["tmdb_id"] = String(id) }
            else { values["query"] = query.title.title.lowercased() }
            if values["imdb_id"] == nil, values["tmdb_id"] == nil {
                values["season_number"] = String(episode.season)
                values["episode_number"] = String(episode.number)
            }
        } else if let id = imdb(ids.imdb) {
            values["imdb_id"] = id
        } else if let id = ids.tmdb {
            values["tmdb_id"] = String(id)
        } else {
            values["query"] = query.title.title.lowercased()
            values["year"] = query.title.year.map(String.init)
        }
        return values.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    private func link(to file: Int, _ session: OpenSubtitlesTokens.Session) async throws -> Link {
        var request = request(session.host, "download")
        request.httpMethod = "POST"
        request.setValue("Bearer \(session.token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(["file_id": file])
        return try await http.json(Link.self, request)
    }

    private func request(_ host: String, _ path: String, _ parameters: [(String, String?)] = []) -> URLRequest {
        var request = URLRequest(url: SubtitleHTTP.url("https://\(host)/api/v1/\(path)", parameters))
        request.setValue(appKey, forHTTPHeaderField: "Api-Key")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    private struct LoginAnswer: Decodable {
        let token: String
        let base_url: String?
    }

    private struct Link: Decodable { let link: String }

    private struct SearchAnswer: Decodable {
        struct Entry: Decodable { let attributes: Attributes }
        struct File: Decodable {
            let file_id: Int
            let file_name: String?
        }
        struct Attributes: Decodable {
            let language: String?
            let download_count: Int?
            let hearing_impaired: Bool?
            let foreign_parts_only: Bool?
            let from_trusted: Bool?
            let ai_translated: Bool?
            let machine_translated: Bool?
            let moviehash_match: Bool?
            let fps: LooseNumber?
            let release: String?
            let files: [File]?

            var subtitle: OnlineSubtitle? {
                // Several files are one movie cut in parts, which no longer match the file playing.
                guard let language, let file = files?.first, files?.count == 1 else { return nil }
                return OnlineSubtitle(
                    source: .openSubtitles, fileID: String(file.file_id), language: String(language.lowercased().prefix(2)),
                    releases: [release, file.file_name].compactMap { $0 }.filter { !$0.isEmpty },
                    isHearingImpaired: hearing_impaired == true, isForced: foreign_parts_only == true,
                    isMachineMade: ai_translated == true || machine_translated == true,
                    matchesHash: moviehash_match == true, isTrusted: from_trusted == true,
                    downloads: download_count ?? 0, framesPerSecond: fps?.value)
            }
        }
        let data: Readable<Entry>
    }
}

/// The signed-in sessions, in memory only.
nonisolated final class OpenSubtitlesTokens: Sendable {
    struct Session: Sendable {
        let token: String
        let host: String
        let at: Date
    }

    static let shared = OpenSubtitlesTokens()
    private let sessions = Mutex<[SubtitleLogin: Session]>([:])

    func session(for login: SubtitleLogin) -> Session? {
        sessions.withLock { $0[login] }.flatMap { Date.now.timeIntervalSince($0.at) < 23 * 3600 ? $0 : nil }
    }

    func keep(_ session: Session, for login: SubtitleLogin) { sessions.withLock { $0[login] = session } }
    func forget(_ login: SubtitleLogin) { sessions.withLock { $0[login] = nil } }
}
