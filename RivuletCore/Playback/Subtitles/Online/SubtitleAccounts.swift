// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import Observation

/// The person's account on a source: a key, and a name and a password where it wants them too.
nonisolated struct SubtitleLogin: Codable, Hashable, Sendable {
    let key: String
    var name = ""
    var password = ""
}

nonisolated extension SubtitleSourceKind {
    enum SignIn: Sendable { case none, key, keyAndPassword }

    var signIn: SignIn {
        switch self {
        case .subvault: .none
        case .subdl, .subSource: .key
        case .openSubtitles: .keyAndPassword
        }
    }

    /// Where a person signed in to the service makes a key.
    var keyPage: URL? {
        switch self {
        case .subvault: nil
        case .subdl: URL(string: "https://subdl.com/panel/api")
        case .subSource: URL(string: "https://subsource.net/dashboard/api")
        case .openSubtitles: URL(string: "https://www.opensubtitles.com/en/consumers")
        }
    }

    fileprivate var keychainKey: String { "subtitles.\(rawValue)" }

    /// One entry per service, so each can be signed out of on its own.
    var syncID: String { "\(SubtitleAccounts.syncKind):\(rawValue)" }
    init?(syncID: String) {
        let prefix = SubtitleAccounts.syncKind + ":"
        guard syncID.hasPrefix(prefix) else { return nil }
        self.init(rawValue: String(syncID.dropFirst(prefix.count)))
    }
}

/// The person's own accounts on the subtitle services, in this device's Keychain.
@Observable @MainActor
final class SubtitleAccounts {
    static let shared = SubtitleAccounts()
    nonisolated static let syncKind = "subtitles"

    private(set) var logins: [SubtitleSourceKind: SubtitleLogin] = [:]
    @ObservationIgnored private let http: SubtitleHTTP

    init(http: SubtitleHTTP = SubtitleHTTP()) {
        self.http = http
        for kind in SubtitleSourceKind.allCases {
            logins[kind] = KeychainHelper.get(kind.keychainKey).flatMap { try? JSONDecoder().decode(SubtitleLogin.self, from: Data($0.utf8)) }
        }
    }

    /// The sources a search can use now.
    var sources: [any SubtitleSource] { SubtitleSourceKind.allCases.compactMap { source($0, logins[$0]) } }

    /// Saves the account once the service has accepted it.
    func connect(_ kind: SubtitleSourceKind, key: String, name: String = "", password: String = "") async throws {
        let login = SubtitleLogin(key: key.trimmingCharacters(in: .whitespacesAndNewlines),
                                  name: name.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
        try await acceptAndSave(kind, login)
        CloudSync.shared.accountsChanged()
    }

    /// Takes the account another device connected with, once the service has accepted it.
    func adopt(_ kind: SubtitleSourceKind, _ login: SubtitleLogin) async -> AdoptOutcome {
        do {
            try await acceptAndSave(kind, login)
            return logins[kind] == login ? .adopted : .refused
        } catch SubtitleSourceError.wrongAccount {
            return .refused
        } catch {
            return .unavailable
        }
    }

    private func acceptAndSave(_ kind: SubtitleSourceKind, _ login: SubtitleLogin) async throws {
        switch source(kind, login) {
        case let source as OpenSubtitlesSource: try await source.signedIn()
        case let source as SubDLSource: try await source.checkAccount()
        case let source as SubSourceSource: try await source.checkAccount()
        default: return
        }
        guard let text = try? String(data: JSONEncoder().encode(login), encoding: .utf8),
              KeychainHelper.set(text, forKey: kind.keychainKey) else { throw SubtitleSourceError.notSaved }
        if let old = logins.updateValue(login, forKey: kind), old != login { OpenSubtitlesTokens.shared.forget(old) }
    }

    func disconnect(_ kind: SubtitleSourceKind, scope: SignOutScope = .thisDevice) {
        if scope != .syncedRemoval { CloudSync.shared.signedOut(accountID: kind.syncID, identity: nil, scope: scope) }
        KeychainHelper.delete(kind.keychainKey)
        if let login = logins.removeValue(forKey: kind) { OpenSubtitlesTokens.shared.forget(login) }
    }

    /// Nil without the account it needs.
    private func source(_ kind: SubtitleSourceKind, _ login: SubtitleLogin?) -> (any SubtitleSource)? {
        switch kind {
        case .subvault: SubvaultSource(http: http)
        case .subdl: login.map { SubDLSource(key: $0.key, http: http) }
        case .subSource: login.map { SubSourceSource(key: $0.key, http: http) }
        case .openSubtitles: login.map { OpenSubtitlesSource(login: $0, http: http) }
        }
    }
}
