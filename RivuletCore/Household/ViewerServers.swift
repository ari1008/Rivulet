// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// The media servers as the people at home use them: each server's signed-in users, and the one in place.
@MainActor
struct ViewerServers {
    struct Server {
        let kind: MediaProviderKind
        let users: () -> [OtherServerKind.ServerUser]
        let enterUser: (String) async -> ServerUserSwitchResult
        /// Name, password: fails when they are not the user's.
        let checkPassword: (String, String) async throws -> Void
    }

    let servers: [Server]

    static let signedIn = ViewerServers(servers: OtherServerKind.all.map {
        Server(kind: $0.kind, users: $0.users, enterUser: $0.enterUser, checkPassword: $0.addUser)
    })

    func activeUser(_ kind: MediaProviderKind) -> String? {
        servers.first { $0.kind == kind }?.users().first(where: \.isActive)?.id
    }

    /// The server user whose password can stand in for `viewer`'s forgotten code.
    func account(of viewer: Viewer) -> (server: Server, name: String)? {
        for server in servers {
            let users = server.users()
            let user = viewer.serverUsers?[server.kind.rawValue].map { id in users.first { $0.id == id } } ?? users.first(where: \.isActive)
            if let user { return (server, user.name) }
        }
        return nil
    }

    /// Puts each server on `viewer`'s user, or on the first person's for who has none of their own. Says what went
    /// wrong, with every server then back where it was. The first person always comes in: they are the one who can
    /// sign in again.
    func follow(_ viewer: Viewer, first: Viewer?) async -> String? {
        var left: [(server: Server, userID: String)] = []
        for server in servers {
            let own = viewer.serverUsers?[server.kind.rawValue], users = server.users()
            // Signed out of this server: nothing to keep apart.
            guard let wanted = own ?? first?.serverUsers?[server.kind.rawValue],
                  let active = users.first(where: \.isActive), active.id != wanted else { continue }
            let problem: String?
            if let user = users.first(where: { $0.id == wanted }) {
                let result = await server.enterUser(wanted)
                if result.didSwitch { left.append((server, active.id)) }
                problem = result.message(userName: user.name)
            } else {
                problem = own == nil ? nil : String(localized: "\(viewer.name)'s \(server.kind.displayName) user isn't signed in on this device. Add it under Account, in the first person's profile.")
            }
            guard let problem, !viewer.isFirst else { continue }
            for (server, userID) in left { _ = await server.enterUser(userID) }
            return problem
        }
        return nil
    }
}
