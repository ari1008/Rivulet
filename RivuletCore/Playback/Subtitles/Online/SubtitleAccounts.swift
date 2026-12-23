// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import Observation

/// What a source asks a person for: a name and a password, or a key alone (`name` is then empty).
nonisolated struct SubtitleLogin: Codable, Hashable, Sendable {
    var name = ""
    let secret: String
}

nonisolated extension SubtitleSourceKind {
    enum SignIn: Sendable { case none, key, nameAndPassword }

    var signIn: SignIn {
        switch self {
        case .subvault: .none
        case .subdl, .subSource: .key
        case .openSubtitles: .nameAndPassword
        }
    }

    /// Where a person creates the account or the key.
    var accountPage: URL? {
        switch self {
        case .subvault: nil
        case .subdl: URL(string: "https://subdl.com/panel/api")
        case .subSource: URL(string: "https://subsource.net/dashboard/api")
        case .openSubtitles: URL(string: "https://www.opensubtitles.com/users/sign_up")
        }
    }

    /// False when this copy of the app can't use it at all.
    var isOffered: Bool { self != .openSubtitles || OpenSubtitlesKey.bundled != nil }

    fileprivate var keychainKey: String { "subtitles.\(rawValue)" }
}

/// The person's own accounts on the subtitle services, in this device's Keychain.
@Observable @MainActor
final class SubtitleAccounts {
    static let shared = SubtitleAccounts()

    private(set) var logins: [SubtitleSourceKind: SubtitleLogin] = [:]
    @ObservationIgnored private let http: SubtitleHTTP
    @ObservationIgnored private let openSubtitlesKey: String?

    init(http: SubtitleHTTP = SubtitleHTTP(), openSubtitlesKey: String? = OpenSubtitlesKey.bundled) {
        self.http = http
        self.openSubtitlesKey = openSubtitlesKey
        for kind in SubtitleSourceKind.allCases {
            logins[kind] = KeychainHelper.get(kind.keychainKey).flatMap { try? JSONDecoder().decode(SubtitleLogin.self, from: Data($0.utf8)) }
        }
    }

    /// The sources a search can use now.
    var sources: [any SubtitleSource] { SubtitleSourceKind.allCases.compactMap { source($0, logins[$0]) } }

    /// Saves the account once the service has accepted it.
    func connect(_ kind: SubtitleSourceKind, name: String = "", secret: String) async throws {
        let login = SubtitleLogin(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                  secret: kind.signIn == .key ? secret.trimmingCharacters(in: .whitespacesAndNewlines) : secret)
        switch source(kind, login) {
        case let source as OpenSubtitlesSource: try await source.signedIn()
        case let source as SubDLSource: try await source.checkAccount()
        case let source as SubSourceSource: try await source.checkAccount()
        default: return
        }
        guard let text = try? String(data: JSONEncoder().encode(login), encoding: .utf8),
              KeychainHelper.set(text, forKey: kind.keychainKey) else { throw SubtitleSourceError.notSaved }
        logins[kind] = login
    }

    func disconnect(_ kind: SubtitleSourceKind) {
        KeychainHelper.delete(kind.keychainKey)
        if let login = logins.removeValue(forKey: kind) { OpenSubtitlesTokens.shared.forget(login) }
    }

    /// Nil without the account it needs.
    private func source(_ kind: SubtitleSourceKind, _ login: SubtitleLogin?) -> (any SubtitleSource)? {
        switch kind {
        case .subvault: SubvaultSource(http: http)
        case .subdl: login.map { SubDLSource(key: $0.secret, http: http) }
        case .subSource: login.map { SubSourceSource(key: $0.secret, http: http) }
        case .openSubtitles:
            if let openSubtitlesKey, let login {
                OpenSubtitlesSource(appKey: openSubtitlesKey, login: login, http: http)
            } else { nil }
        }
    }
}
