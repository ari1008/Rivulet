// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import CryptoKit
import Foundation

/// One server's catalog as kept on the device between launches.
nonisolated struct CatalogSnapshot: Codable, Sendable {
    struct Library: Codable, Sendable {
        let id: String
        /// How many titles the server counted; another count means it is out of date.
        let total: Int
        let fetchedAt: Date
        var entries: [CatalogEntry]
    }

    var libraries: [Library] = []

    var entries: [CatalogEntry] { libraries.flatMap(\.entries) }
}

/// Snapshots in Caches, one compressed file per server and account. Losing one only costs a new download.
nonisolated struct CatalogFiles: Sendable {
    /// Part of the file name: raise it when `CatalogEntry` changes shape.
    private static let version = 2
    /// A file not written for this long belongs to a server or account no longer used.
    private static let lifetime: TimeInterval = 30 * 24 * 3600

    var directory = URL.cachesDirectory.appending(path: "LibraryCatalog", directoryHint: .isDirectory)

    func load(_ key: String) -> CatalogSnapshot? {
        guard let packed = try? Data(contentsOf: url(key)),
              let data = try? (packed as NSData).decompressed(using: .lzfse) as Data else { return nil }
        return try? JSONDecoder().decode(CatalogSnapshot.self, from: data)
    }

    func save(_ snapshot: CatalogSnapshot, key: String) throws {
        let data = try JSONEncoder().encode(snapshot)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try ((data as NSData).compressed(using: .lzfse) as Data).write(to: url(key), options: .atomic)
    }

    func removeExpired(now: Date = .now) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files {
            let written = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if now.timeIntervalSince(written ?? .distantPast) > Self.lifetime { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// Hashed: the key holds the server's id and the account's.
    private func url(_ key: String) -> URL {
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appending(path: "\(name).v\(Self.version)")
    }
}
