// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The Seerr and MDBList accounts in the iCloud vault. Trakt and Simkl stay out: their tokens are renewed
/// by whichever device uses them, which ends the other devices' copy. They sign in with a code, not a password.
extension SyncedAccountKind {
    static var seerr: SyncedAccountKind { .seerr(.shared) }
    static var mdblist: SyncedAccountKind { .mdblist(.shared) }

    static func seerr(_ session: SeerrSession) -> SyncedAccountKind {
        SyncedAccountKind(
            kind: SeerrSession.syncID, updatesInPlace: true,
            export: {
                guard let body = session.syncBody else { return [] }
                return [AccountExport(id: SeerrSession.syncID, kind: SeerrSession.syncID, identity: nil, body: SyncBodies.encode(body))]
            },
            adopt: { entry in
                guard let body = SyncBodies.decode(SeerrSession.SyncBody.self, entry.body) else { return .refused }
                return await session.adopt(body)
            },
            remove: { _ in session.signOut(scope: .syncedRemoval) })
    }

    static func mdblist(_ account: MDBListAccount) -> SyncedAccountKind {
        SyncedAccountKind(
            kind: MDBListAccount.syncID, updatesInPlace: true,
            export: {
                guard let key = account.apiKey else { return [] }
                return [AccountExport(id: MDBListAccount.syncID, kind: MDBListAccount.syncID, identity: nil, body: SyncBodies.encode(["key": key]))]
            },
            adopt: { entry in
                guard let key = SyncBodies.decode([String: String].self, entry.body)?["key"] else { return .refused }
                return await account.adopt(key)
            },
            remove: { _ in account.disconnect(scope: .syncedRemoval) })
    }
}
