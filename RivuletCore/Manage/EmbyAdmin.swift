// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// A user of the Emby server, as its administrator sees them.
nonisolated struct ManagedUser: Decodable, Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let lastActivity: Date?
    /// Sent back whole: the server takes a missing setting for its default.
    var policy: [String: AnyJSON]

    private struct DTO: Decodable {
        let id: EmbyID
        let name: String?
        let lastActivityDate: String?
        let policy: [String: AnyJSON]?
    }

    init(from decoder: Decoder) throws {
        let dto = try DTO(from: decoder)
        id = dto.id.value
        name = dto.name ?? ""
        lastActivity = EmbyJSON.date(dto.lastActivityDate)
        policy = dto.policy ?? [:]
    }

    /// What an administrator can turn on or off for someone.
    enum Permission: String, CaseIterable, Identifiable, Sendable {
        case liveTV = "EnableLiveTvAccess"
        case downloads = "EnableContentDownloading"
        case away = "EnableRemoteAccess"
        var id: Self { self }

        var title: String {
            switch self {
            case .liveTV: String(localized: "Live TV on the Server")
            case .downloads: String(localized: "Downloads")
            case .away: String(localized: "Watch Away from Home")
            }
        }
    }

    var isAdministrator: Bool { policy["IsAdministrator"] == .bool(true) }
    var isDisabled: Bool { policy["IsDisabled"] == .bool(true) }
    func allows(_ permission: Permission) -> Bool { policy[permission.rawValue] != .bool(false) }

    static let streamLimitKey = "SimultaneousStreamLimit"
    /// Screens at once; nil for no limit, which Emby writes 0.
    var streamLimit: Int? {
        guard case .int(let limit) = policy[Self.streamLimitKey], limit > 0 else { return nil }
        return Int(limit)
    }
    /// The limits to choose from, with the one in place when it is another.
    static func streamLimits(with current: Int?) -> [Int] { Set(Array(1...5) + [current].compactMap(\.self)).sorted() }
}

/// Someone watching now, on any app of the server.
nonisolated struct ManagedSession: Identifiable, Equatable, Sendable {
    let id: String
    let userName: String
    let device: String
    let title: String
    /// 0 to 1.
    let progress: Double?
    let isPaused: Bool
}

/// What only an administrator of the signed-in Emby server may ask it. The server checks every call itself.
struct EmbyAdmin {
    let client: EmbyClient
    let userID: String
    let serverName: String

    /// Nil unless the first person is here, and their Emby user is an administrator.
    @MainActor static var signedIn: EmbyAdmin? {
        guard ViewerStore.shared.isManager, !PlexUserProfileManager.shared.isRestrictedProfile,
              let account = EmbySession.account, account.policy.isAdministrator,
              let token = CredentialRegistry.shared.token(for: .server(providerID: account.providerID)) else { return nil }
        return EmbyAdmin(client: EmbyClient(baseURL: account.serverURL, token: token), userID: account.userID, serverName: account.serverName)
    }

    func users() async throws -> [ManagedUser] {
        nonisolated struct Page: Decodable, Sendable { let items: [ManagedUser] }
        let page: Page = try await client.get("Users/Query")
        return page.items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func sessions() async throws -> [ManagedSession] {
        nonisolated struct Session: Decodable, Sendable {
            struct Item: Decodable, Sendable { let name: String?; let seriesName: String?; let runTimeTicks: Int64? }
            struct State: Decodable, Sendable { let positionTicks: Int64?; let isPaused: Bool? }
            let id: String?
            let userName: String?
            let deviceName: String?
            let client: String?
            let nowPlayingItem: Item?
            let playState: State?
        }
        let sessions: [Session] = try await client.get("Sessions")
        return sessions.compactMap { session in
            guard let item = session.nowPlayingItem, let id = session.id else { return nil }
            let length = EmbyTicks.seconds(item.runTimeTicks) ?? 0
            return ManagedSession(
                id: id, userName: session.userName ?? "", device: session.deviceName ?? session.client ?? "",
                title: [item.seriesName, item.name].compactMap(\.self).joined(separator: " · "),
                progress: length > 0 ? min(1, (EmbyTicks.seconds(session.playState?.positionTicks) ?? 0) / length) : nil,
                isPaused: session.playState?.isPaused == true)
        }
    }

    /// Changes one setting of a user, over what the server has now: another device may have changed the others.
    func set(_ key: String, to value: AnyJSON, for id: String) async throws -> ManagedUser {
        var user: ManagedUser = try await client.get("Users/\(id)")
        user.policy[key] = value
        try await client.post("Users/\(id)/Policy", body: user.policy)
        return user
    }

    /// The new account has a password from the start, or it is not kept: without one, anyone could enter it.
    func addUser(_ name: String, password: String) async throws {
        nonisolated struct New: Encodable, Sendable { let name: String }
        nonisolated struct Password: Encodable, Sendable { let id: String; let newPw: String }
        let user: ManagedUser = try await client.post("Users/New", body: New(name: name))
        do {
            try await client.post("Users/\(user.id)/Password", body: Password(id: user.id, newPw: password))
        } catch {
            try? await client.delete("Users/\(user.id)")
            throw error
        }
    }
}
