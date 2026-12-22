// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import Observation

nonisolated enum MDBListError: Error, Equatable, LocalizedError {
    case unreachable
    case wrongKey
    case limitReached
    case server(Int)

    var errorDescription: String? {
        switch self {
        case .unreachable: String(localized: "The service can't be reached. Check your connection.")
        case .wrongKey: String(localized: "MDBList doesn't know this API key.")
        case .limitReached: String(localized: "You've reached MDBList's limit for today.")
        case .server(let status): String(localized: "The service answered with an error (\(status)).")
        }
    }
}

/// mdblist.com with the person's own API key: scores from every review site, and lists that update themselves.
nonisolated struct MDBListClient: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    let apiKey: String
    var transport: Transport = { try await URLSession.shared.data(for: $0) }

    /// The account's name; throws `wrongKey` for a key MDBList doesn't know.
    func userName() async throws -> String {
        struct User: Decodable { let username: String?; let name: String? }
        let user = try await get(User.self, "user")
        return user.name ?? user.username ?? ""
    }

    /// `type` is "movie" or "show".
    func ratings(type: String, tmdbID: String) async throws -> [MediaRating] {
        struct Title: Decodable { let ratings: [Entry]? }
        struct Entry: Decodable { let source: String?; let value: Double? }
        let entries = try await get(Title.self, "tmdb/\(type)/\(tmdbID)/").ratings ?? []
        return MediaRating.ordered(entries.map { entry in
            guard let source = entry.source, let value = entry.value else { return nil }
            return MediaRating(mdblist: source, value: value)
        })
    }

    func get<T: Decodable>(_ type: T.Type, _ path: String, _ query: [String: String] = [:]) async throws -> T {
        var url = URL(string: "https://api.mdblist.com/" + path)!
        url.append(queryItems: query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            + [URLQueryItem(name: "apikey", value: apiKey)])
        let data: Data, status: Int
        do {
            let (body, response) = try await transport(URLRequest(url: url, timeoutInterval: 15))
            (data, status) = (body, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            if isCancellationError(error) { throw CancellationError() }
            throw MDBListError.unreachable
        }
        switch status {
        case 200: break
        case 401, 403: throw MDBListError.wrongKey
        case 429: throw MDBListError.limitReached
        default: throw MDBListError.server(status)
        }
        guard let value = try? JSONDecoder().decode(T.self, from: data) else { throw MDBListError.server(status) }
        return value
    }
}

nonisolated extension MediaRating {
    /// MDBList's names and native scales, which the insights Worker passes on as they are.
    init?(mdblist source: String, value: Double) {
        switch source {
        case "tomatoes": self.init(value / 10, source: .rottenTomatoes)
        case "popcorn": self.init(value / 10, source: .rottenTomatoesAudience)
        case "imdb": self.init(value, source: .imdb)
        case "metacritic": self.init(value / 10, source: .metacritic)
        case "letterboxd": self.init(value * 2, source: .letterboxd)
        case "tmdb": self.init(value / 10, source: .tmdb)
        default: return nil
        }
    }
}

/// The MDBList account: a key in the Keychain.
@Observable @MainActor
final class MDBListAccount {
    static let shared = MDBListAccount()
    nonisolated static let syncID = "mdblist"
    static let keychainKey = "mdblist.apiKey"

    private(set) var apiKey: String?
    @ObservationIgnored private let transport: MDBListClient.Transport?

    init(transport: MDBListClient.Transport? = nil) {
        self.transport = transport
        apiKey = KeychainHelper.get(Self.keychainKey)
    }

    var isConnected: Bool { apiKey != nil }
    var client: MDBListClient? { apiKey.map(client) }

    func connect(_ key: String) async throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try await client(key).userName()
        guard KeychainHelper.set(key, forKey: Self.keychainKey) else { throw MDBListError.wrongKey }
        apiKey = key
        CloudSync.shared.accountsChanged()
    }

    /// Takes the key another device connected with, once MDBList has accepted it.
    func adopt(_ key: String) async -> AdoptOutcome {
        do {
            _ = try await client(key).userName()
        } catch MDBListError.wrongKey {
            return .refused
        } catch {
            return .unavailable
        }
        guard KeychainHelper.set(key, forKey: Self.keychainKey) else { return .unavailable }
        apiKey = key
        return .adopted
    }

    func disconnect(scope: SignOutScope = .thisDevice) {
        if scope != .syncedRemoval { CloudSync.shared.signedOut(accountID: Self.syncID, identity: nil, scope: scope) }
        KeychainHelper.delete(Self.keychainKey)
        apiKey = nil
    }

    private func client(_ key: String) -> MDBListClient {
        guard let transport else { return MDBListClient(apiKey: key) }
        return MDBListClient(apiKey: key, transport: transport)
    }
}
