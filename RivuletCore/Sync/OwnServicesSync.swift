// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The Seerr, MDBList, TMDB and subtitle accounts in the iCloud vault. Trakt and Simkl stay out: their tokens are renewed
/// by whichever device uses them, which ends the other devices' copy. They sign in with a code, not a password.
extension SyncedAccountKind {
    static var seerr: SyncedAccountKind { .seerr(.shared) }
    static var mdblist: SyncedAccountKind { .mdblist(.shared) }
    static var tmdb: SyncedAccountKind { .tmdb(.shared) }
    static var subtitles: SyncedAccountKind { .subtitles(.shared) }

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

    static func tmdb(_ account: TMDBAccount) -> SyncedAccountKind {
        SyncedAccountKind(
            kind: TMDBAccount.syncID, updatesInPlace: true,
            export: {
                guard let key = account.savedKey else { return [] }
                return [AccountExport(id: TMDBAccount.syncID, kind: TMDBAccount.syncID, identity: nil, body: SyncBodies.encode(["key": key]))]
            },
            adopt: { entry in
                guard let key = SyncBodies.decode([String: String].self, entry.body)?["key"] else { return .refused }
                return await account.adopt(key)
            },
            remove: { _ in await account.disconnect(scope: .syncedRemoval) })
    }

    static func subtitles(_ accounts: SubtitleAccounts) -> SyncedAccountKind {
        SyncedAccountKind(
            kind: SubtitleAccounts.syncKind, updatesInPlace: true,
            export: {
                accounts.logins.map { kind, login in
                    AccountExport(id: kind.syncID, kind: SubtitleAccounts.syncKind, identity: nil, body: SyncBodies.encode(login))
                }
            },
            adopt: { entry in
                guard let kind = SubtitleSourceKind(syncID: entry.id),
                      let login = SyncBodies.decode(SubtitleLogin.self, entry.body) else { return .refused }
                return await accounts.adopt(kind, login)
            },
            remove: { entry in
                guard let kind = SubtitleSourceKind(syncID: entry.id) else { return }
                accounts.disconnect(kind, scope: .syncedRemoval)
            })
    }
}
