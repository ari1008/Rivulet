// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import Observation

nonisolated extension Notification.Name {
    /// The person's TMDB key was saved or removed: pages fed by TMDB ask again.
    static let tmdbKeyChanged = Notification.Name("tmdbKeyChanged")
}

nonisolated enum TMDBKeyError: Error, Equatable, LocalizedError {
    case unreachable
    case wrongKey
    case notSaved
    case server(Int)

    var errorDescription: String? {
        switch self {
        case .unreachable: String(localized: "The service can't be reached. Check your connection.")
        case .wrongKey: String(localized: "TMDB doesn't know this API key.")
        case .notSaved: String(localized: "The key couldn't be saved in the Keychain.")
        case .server(let status): String(localized: "The service answered with an error (\(status)).")
        }
    }
}

/// The person's own TMDB key, in this device's Keychain. Without one, `TMDBCredential.bundled` serves.
@Observable @MainActor
final class TMDBAccount {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// Read at launch by the tvOS and iOS apps, so the first request already has the key. The Mac app has no field for it yet.
    static let shared = TMDBAccount()
    nonisolated static let syncID = "tmdb"
    static let keychainKey = "tmdb.apiKey"

    private(set) var hasKey = false
    @ObservationIgnored private let transport: Transport

    init(transport: @escaping Transport = { try await TMDBTransport.makeSession().data(for: $0) }) {
        self.transport = transport
        use(KeychainHelper.get(Self.keychainKey).flatMap(TMDBCredential.init))
    }

    /// Saves the key once TMDB has accepted it.
    func connect(_ text: String) async throws {
        try await acceptAndSave(text)
        CloudSync.shared.accountsChanged()
    }

    /// Takes the key another device connected with, once TMDB has accepted it.
    func adopt(_ text: String) async -> AdoptOutcome {
        do {
            try await acceptAndSave(text)
            return .adopted
        } catch TMDBKeyError.wrongKey {
            return .refused
        } catch {
            return .unavailable
        }
    }

    private func acceptAndSave(_ text: String) async throws {
        guard let credential = TMDBCredential(text), let request = credential.request("/authentication") else { throw TMDBKeyError.wrongKey }
        let status: Int
        do {
            status = try await (transport(request).1 as? HTTPURLResponse)?.statusCode ?? 0
        } catch {
            throw TMDBKeyError.unreachable
        }
        switch status {
        case 200: break
        case 401, 403: throw TMDBKeyError.wrongKey
        default: throw TMDBKeyError.server(status)
        }
        guard KeychainHelper.set(text.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.keychainKey) else { throw TMDBKeyError.notSaved }
        await change(to: credential)
    }

    /// What iCloud carries: the key as it was typed.
    var savedKey: String? { hasKey ? KeychainHelper.get(Self.keychainKey) : nil }

    func disconnect(scope: SignOutScope = .thisDevice) async {
        if scope != .syncedRemoval { CloudSync.shared.signedOut(accountID: Self.syncID, identity: nil, scope: scope) }
        KeychainHelper.delete(Self.keychainKey)
        await change(to: nil)
    }

    private func use(_ credential: TMDBCredential?) {
        TMDBCredential.setTyped(credential)
        hasKey = credential != nil
    }

    private func change(to credential: TMDBCredential?) async {
        use(credential)
        await TMDBDiscoverService.shared.forgetListFailures()
        NotificationCenter.default.post(name: .tmdbKeyChanged, object: nil)
    }
}
