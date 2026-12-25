// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import CryptoKit
import Foundation

/// Home as it last was, kept on the device so a launch opens on it while the servers are asked again.
nonisolated struct HomeSnapshot: Codable, Sendable {
    struct Server: Codable, Sendable {
        /// The account the rows were read for (`LibraryCatalog.accountKey`).
        let account: String
        let rows: HomeFeed.ServerRows
    }

    /// Who was watching. Someone else never sees it.
    let owner: String
    /// By provider id.
    let servers: [String: Server]
    let personalRows: [PersonalRow]
    /// The hero's trending titles.
    let trending: [MediaItem]

    /// What may be shown to `owner` with `accounts` signed in (account by provider id): a server signed out, or signed
    /// in as another user, leaves nothing behind.
    func shown(to owner: String, accounts: [String: String]) -> HomeSnapshot? {
        guard owner == self.owner else { return nil }
        let servers = servers.filter { accounts[$0.key] == $0.value.account }
        guard !servers.isEmpty else { return nil }
        return HomeSnapshot(owner: owner, servers: servers,
                            personalRows: personalRows.filter { servers[$0.providerID] != nil },
                            trending: trending.filter { servers[$0.ref.providerID] != nil })
    }
}

/// Reads and writes the snapshot off the main actor. Encrypted: a picture's address can hold the server's token.
actor HomeSnapshotStore {
    private static let name = "home"
    private let files: SealedFiles

    init(directory: URL = URL.cachesDirectory.appending(path: "Home", directoryHint: .isDirectory),
         key: @escaping @Sendable () -> SymmetricKey? = { SealedFiles.keychainKey("homeSnapshotKey") }) {
        files = SealedFiles(directory: directory, key: key)
    }

    nonisolated func load() -> HomeSnapshot? { files.read(HomeSnapshot.self, Self.name) }

    func save(_ snapshot: HomeSnapshot) { files.write(snapshot, Self.name) }

    func clear() { files.clear() }
}
