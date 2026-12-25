// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import Observation

/// The signed-in Seerr server. The address and name are preferences; the credential stays in the Keychain,
/// and the password is never stored. Each person signs in with their own account, so a request waits for an answer
/// under their name; the first person's is also in iCloud.
@Observable @MainActor
final class SeerrSession {
    static let shared = SeerrSession()

    nonisolated struct Account: Codable, Equatable {
        let serverURL: URL
        let serverName: String
        let userID: Int
        let userName: String
    }

    /// What iCloud carries, in its encrypted record.
    nonisolated struct SyncBody: Codable, Equatable {
        let account: Account
        let credential: String
    }

    enum SignInMethod: Hashable { case mediaServer, seerr, apiKey }

    nonisolated static let syncID = "seerr"
    nonisolated static let accountKey = "seerrAccount"
    static let credentialKey = "seerrCredential"

    private(set) var account: Account? {
        didSet { if account != oldValue { feed = SeerrFeed() } }
    }
    /// What the Requests page last showed this account, so it opens on it.
    private(set) var feed = SeerrFeed()
    /// Bumped when a request is made or taken back, so pages showing its state ask again.
    private(set) var revision = 0

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let transport: SeerrClient.Transport?
    @ObservationIgnored private var credential: SeerrCredential?
    /// Whose account this is (`Viewer.suffix`), nil for the first person.
    private var viewer: String?

    init(defaults: UserDefaults = .standard, transport: SeerrClient.Transport? = nil) {
        self.defaults = defaults
        self.transport = transport
        use(viewer: defaults.string(forKey: ViewerKeys.activeKey))
    }

    // MARK: - Whose account

    /// Someone else is here, with their own account or none yet.
    func use(viewer: String?) {
        let saved = saved(for: viewer)
        self.viewer = viewer
        credential = saved?.credential
        account = saved?.account
        revision += 1
    }

    /// Everything a person who left the app had here.
    static func forget(viewer: String) { KeychainHelper.delete(ViewerKeys.key(credentialKey, viewer: viewer)) }

    private func saved(for viewer: String?) -> (account: Account, credential: SeerrCredential)? {
        guard let data = defaults.data(forKey: ViewerKeys.key(Self.accountKey, viewer: viewer)),
              let account = try? JSONDecoder().decode(Account.self, from: data),
              let credential = KeychainHelper.get(ViewerKeys.key(Self.credentialKey, viewer: viewer)).flatMap(SeerrCredential.init(stored:))
        else { return nil }
        return (account, credential)
    }

    /// The home's server, which the others sign in to with their own account.
    var homeServer: URL? { saved(for: nil)?.account.serverURL }

    var isSignedIn: Bool { account != nil }
    /// Whether the Requests page shows: signed in, or invited to. Not for a child: it lists films of every kind.
    var isOffered: Bool {
        // Read first, so a view asking follows the account.
        let isSignedIn = isSignedIn
        return ViewerStore.shared.childAge == nil && (isSignedIn || viewer != nil && homeServer != nil)
    }

    /// The client for the signed-in server, nil when signed out.
    var client: SeerrClient? {
        account.map { makeClient($0.serverURL, credential) }
    }

    /// What the server at this address is, before anyone signs in.
    func probe(_ address: String) async throws -> (info: SeerrServerInfo, baseURL: URL) {
        guard let url = URL(string: sanitizeURL(address)), url.host() != nil else { throw SeerrError.notSeerr }
        return try await makeClient(url, nil).serverInfo()
    }

    /// `user` is a user name, an email or empty, and `secret` a password or the API key, as `method` says.
    func signIn(address: String, method: SignInMethod, user: String, secret: String) async throws {
        let owner = viewer
        let server = try await probe(address)
        let anonymous = makeClient(server.baseURL, nil)
        let signedIn: (user: SeerrUser, credential: SeerrCredential)
        switch method {
        case .mediaServer: signedIn = try await anonymous.signIn(mediaServerUser: user, password: secret)
        case .seerr: signedIn = try await anonymous.signIn(email: user, password: secret)
        case .apiKey:
            let key = SeerrCredential.apiKey(secret.trimmingCharacters(in: .whitespacesAndNewlines))
            do {
                signedIn = (try await makeClient(server.baseURL, key).currentUser(), key)
            } catch SeerrError.signedOut {
                throw SeerrError.wrongCredentials
            }
        }
        let account = Account(serverURL: server.baseURL, serverName: server.info.applicationTitle ?? "Seerr",
                              userID: signedIn.user.id, userName: signedIn.user.displayName ?? user)
        guard keep(account, signedIn.credential, for: owner) else { throw SeerrError.server(nil) }
        if owner == nil { CloudSync.shared.accountsChanged() }
    }

    /// False when the Keychain won't hold the credential.
    private func keep(_ account: Account, _ credential: SeerrCredential, for owner: String?) -> Bool {
        guard let data = try? JSONEncoder().encode(account),
              KeychainHelper.set(credential.stored, forKey: ViewerKeys.key(Self.credentialKey, viewer: owner)) else { return false }
        defaults.set(data, forKey: ViewerKeys.key(Self.accountKey, viewer: owner))
        guard owner == viewer else { return true }
        self.credential = credential
        self.account = account
        revision += 1
        return true
    }

    // MARK: - iCloud

    var syncBody: SyncBody? {
        saved(for: nil).map { SyncBody(account: $0.account, credential: $0.credential.stored) }
    }

    /// Signs in with another device's account, once the server has accepted it from here.
    func adopt(_ body: SyncBody) async -> AdoptOutcome {
        guard let credential = SeerrCredential(stored: body.credential) else { return .refused }
        do {
            _ = try await makeClient(body.account.serverURL, credential).currentUser()
        } catch SeerrError.signedOut {
            return .refused
        } catch {
            return .unavailable
        }
        return keep(body.account, credential, for: nil) ? .adopted : .unavailable
    }

    /// Ends the session on the server too, unless other devices use it. An API key is the server's own, so it stays valid.
    func signOut(scope: SignOutScope = .thisDevice) {
        // Another device only ever removes the first person's.
        let owner = scope == .syncedRemoval ? nil : viewer
        if let saved = saved(for: owner), case .session = saved.credential,
           scope.revokesToken(everShared: owner == nil && CloudSync.shared.wasShared(accountID: Self.syncID)) {
            let client = makeClient(saved.account.serverURL, saved.credential)
            Task { await client.signOut() }
        }
        if scope != .syncedRemoval, owner == nil { CloudSync.shared.signedOut(accountID: Self.syncID, identity: nil, scope: scope) }
        KeychainHelper.delete(ViewerKeys.key(Self.credentialKey, viewer: owner))
        defaults.removeObject(forKey: ViewerKeys.key(Self.accountKey, viewer: owner))
        guard owner == viewer else { return }
        credential = nil
        account = nil
        revision += 1
    }

    func request(_ id: SeerrTitle.ID, seasons: [Int] = []) async throws {
        guard let client else { throw SeerrError.signedOut }
        try await client.request(id, seasons: seasons)
        revision += 1
    }

    func cancel(_ request: SeerrRequest) async throws {
        guard let client else { throw SeerrError.signedOut }
        try await client.cancel(requestID: request.id)
        revision += 1
    }

    private func makeClient(_ url: URL, _ credential: SeerrCredential?) -> SeerrClient {
        var client = SeerrClient(baseURL: url, credential: credential)
        if let transport { client.transport = transport }
        return client
    }
}

nonisolated extension SeerrCredential {
    /// One Keychain string for both kinds.
    var stored: String {
        switch self {
        case .session(let value): "session:" + value
        case .apiKey(let value): "key:" + value
        }
    }

    init?(stored: String) {
        if stored.hasPrefix("session:") {
            self = .session(String(stored.dropFirst("session:".count)))
        } else if stored.hasPrefix("key:") {
            self = .apiKey(String(stored.dropFirst("key:".count)))
        } else {
            return nil
        }
    }
}
