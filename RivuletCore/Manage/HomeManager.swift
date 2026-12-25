// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import Observation

/// The Manage page of whoever runs the Emby server: who is watching, the requests to answer, and what each user may do.
@Observable @MainActor
final class HomeManager {
    /// A request someone else made, and what it asks for.
    struct Pending: Identifiable, Equatable {
        let request: SeerrRequest
        let title: SeerrTitle
        var id: Int { request.id }
    }

    private(set) var users: [ManagedUser] = []
    private(set) var sessions: [ManagedSession] = []
    private(set) var pending: [Pending] = []
    /// Whether Seerr is signed in with an account that may answer requests.
    private(set) var answersRequests = false
    private(set) var hasLoaded = false
    /// Why the server's part could not load.
    private(set) var failure: String?

    @ObservationIgnored private let admin: EmbyAdmin
    @ObservationIgnored private let seerr: SeerrSession
    var serverName: String { admin.serverName }

    init(admin: EmbyAdmin, seerr: SeerrSession) {
        self.admin = admin
        self.seerr = seerr
    }

    /// Nil when `EmbyAdmin.signedIn` is.
    convenience init?() {
        guard let admin = EmbyAdmin.signedIn else { return nil }
        self.init(admin: admin, seerr: .shared)
    }

    /// `EmbySession`'s words for a refusal are about a password, which nobody typed here.
    static func message(for error: Error) -> String {
        if case MediaProviderError.unauthorized = error { return String(localized: "The server didn't allow this.") }
        return EmbySession.failureMessage(for: error)
    }

    static var isOffered: Bool { EmbyAdmin.signedIn != nil }

    func load() async {
        async let requests: Void = loadRequests()
        do {
            users = try await admin.users()
            sessions = try await admin.sessions()
            failure = nil
        } catch {
            if !Task.isCancelled { failure = Self.message(for: error) }
        }
        await requests
        hasLoaded = true
    }

    /// Who is watching, asked again while the page is open.
    func refreshSessions() async {
        if let sessions = try? await admin.sessions(), sessions != self.sessions { self.sessions = sessions }
    }

    /// An administrator can't be shut out or limited from here: it may be the last one, or the person here.
    func canLimit(_ user: ManagedUser) -> Bool { !user.isAdministrator && user.id != admin.userID }

    func set(_ permission: ManagedUser.Permission, _ isOn: Bool, for user: ManagedUser) async throws {
        try await set(permission.rawValue, .bool(isOn), for: user)
    }
    func setDisabled(_ isDisabled: Bool, for user: ManagedUser) async throws { try await set("IsDisabled", .bool(isDisabled), for: user) }
    func setStreamLimit(_ limit: Int?, for user: ManagedUser) async throws {
        try await set(ManagedUser.streamLimitKey, .int(Int64(limit ?? 0)), for: user)
    }

    private func set(_ key: String, _ value: AnyJSON, for user: ManagedUser) async throws {
        guard canLimit(user) else { throw MediaProviderError.unauthorized }
        let changed = try await admin.set(key, to: value, for: user.id)
        if let index = users.firstIndex(where: { $0.id == user.id }) { users[index] = changed }
    }

    func addUser(_ name: String, password: String) async throws {
        try await admin.addUser(name, password: password)
        users = try await admin.users()
    }

    // MARK: - Requests

    private func loadRequests() async {
        guard let client = seerr.client, let me = try? await client.currentUser(), me.canManageRequests,
              let requests = try? await client.pendingRequests() else {
            answersRequests = false
            pending = []
            return
        }
        let titles = await client.titles(Set(requests.map(\.titleID)))
        answersRequests = true
        pending = requests.compactMap { request in titles[request.titleID].map { Pending(request: request, title: $0) } }
    }

    func answer(_ pending: Pending, accept: Bool) async throws {
        guard let client = seerr.client else { throw SeerrError.signedOut }
        try await client.answer(requestID: pending.id, accept: accept)
        self.pending.removeAll { $0.id == pending.id }
    }
}
