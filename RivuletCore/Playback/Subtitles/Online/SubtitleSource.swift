// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The online sources, in the order their copies of one subtitle are tried: the one with the smallest daily limit last.
///
/// To add a source: a case here, a `SubtitleSource` in `Sources/`, and what `SubtitleAccounts` asks for it (`signIn`, `accountPage`, `source`).
nonisolated enum SubtitleSourceKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case subvault, subdl, subSource, openSubtitles

    var id: Self { self }

    /// Brand names, the same in every language.
    var name: String {
        switch self {
        case .subvault: "Subvault"
        case .subdl: "SubDL"
        case .subSource: "SubSource"
        case .openSubtitles: "OpenSubtitles.com"
        }
    }

    var website: URL {
        switch self {
        case .subvault: URL(string: "https://subvault.tv")!
        case .subdl: URL(string: "https://subdl.com")!
        case .subSource: URL(string: "https://subsource.net")!
        case .openSubtitles: URL(string: "https://www.opensubtitles.com")!
        }
    }
}

/// One subtitle an online source offers.
nonisolated struct OnlineSubtitle: Identifiable, Hashable, Sendable {
    let source: SubtitleSourceKind
    /// What the source wants back to download it.
    let fileID: String
    /// ISO 639-1.
    let language: String
    /// The releases it was made for, as the source names them.
    var releases: [String] = []
    var isHearingImpaired = false
    /// Only the lines in a foreign language, not the whole dialogue.
    var isForced = false
    /// Translated by a machine.
    var isMachineMade = false
    /// Made for this very file.
    var matchesHash = false
    var isTrusted = false
    var downloads = 0
    var framesPerSecond: Double?

    var id: String { "\(source.rawValue):\(fileID)" }
}

nonisolated enum SubtitleSourceError: Error, Equatable, LocalizedError {
    case unreachable
    case wrongAccount
    case dailyLimit
    case tooManyRequests
    case server(Int)
    /// The answer holds no subtitle the player can read.
    case unreadable
    case notSaved

    var errorDescription: String? {
        switch self {
        case .unreachable: String(localized: "The service can't be reached. Check your connection.")
        case .wrongAccount: String(localized: "The service refused this account. Check it in Account > Subtitles.")
        case .dailyLimit: String(localized: "Today's download limit is reached.")
        case .tooManyRequests: String(localized: "Too many requests. Try again in a moment.")
        case .server(let status): String(localized: "The service answered with an error (\(status)).")
        case .unreadable: String(localized: "This file isn't a subtitle the player can read.")
        case .notSaved: String(localized: "The account couldn't be saved in the Keychain.")
        }
    }
}

/// An online source of subtitles. It only talks to its service: choosing, saving and showing happen elsewhere.
nonisolated protocol SubtitleSource: Sendable {
    var kind: SubtitleSourceKind { get }
    /// Throws `SubtitleSourceError`. A title the service doesn't have is an empty list.
    func search(_ query: SubtitleQuery) async throws -> [OnlineSubtitle]
    /// The file as the service sends it, a subtitle or a zip of subtitles.
    func download(_ subtitle: OnlineSubtitle) async throws -> Data
}

/// A list that leaves out what it can't read, so one odd row never costs the others.
nonisolated struct Readable<Item: Decodable>: Decodable {
    private struct Row: Decodable {
        let item: Item?
        init(from decoder: any Decoder) throws { item = try? Item(from: decoder) }
    }

    let items: [Item]
    init(from decoder: any Decoder) throws {
        items = try decoder.singleValueContainer().decode([Row].self).compactMap(\.item)
    }
}

/// A number some services write as text.
nonisolated struct LooseNumber: Decodable {
    let value: Double?
    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let number = (try? container.decode(Double.self)) ?? (try? container.decode(String.self)).flatMap(Double.init)
        value = number.flatMap { $0 > 0 ? $0 : nil }
    }
}

/// Sends one request and names its failure. No URL and no answer ever goes in an error: they can hold a key.
nonisolated struct SubtitleHTTP: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// Keeps nothing on disk: a key can ride the URL.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }()

    /// "Tribune v1.4.1": the services ask an app to name itself.
    static let userAgent: String = {
        let info = Bundle.main.infoDictionary
        return "Tribune v\(info?["CFBundleShortVersionString"] as? String ?? "1.0")"
    }()

    var transport: Transport = { try await session.data(for: $0) }

    func data(_ request: URLRequest) async throws -> Data {
        var request = request
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await transport(request)
        } catch {
            try Task.checkCancellation()
            throw SubtitleSourceError.unreachable
        }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: return data
        case 401, 403: throw SubtitleSourceError.wrongAccount
        case 406: throw SubtitleSourceError.dailyLimit
        case 429: throw SubtitleSourceError.tooManyRequests
        case let status: throw SubtitleSourceError.server(status)
        }
    }

    func json<Answer: Decodable>(_ type: Answer.Type, _ request: URLRequest) async throws -> Answer {
        let data = try await data(request)
        do { return try JSONDecoder().decode(type, from: data) } catch { throw SubtitleSourceError.server(200) }
    }

    static func url(_ base: String, _ parameters: [(String, String?)] = []) -> URL {
        var components = URLComponents(string: base)!
        let items = parameters.compactMap { name, value in value.map { URLQueryItem(name: name, value: $0) } }
        if !items.isEmpty { components.queryItems = items }
        return components.url!
    }
}
