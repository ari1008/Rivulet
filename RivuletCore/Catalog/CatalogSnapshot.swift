// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import CryptoKit
import Foundation

/// One server's catalog as kept on the device between launches.
nonisolated struct CatalogSnapshot: Codable, Sendable {
    struct Library: Codable, Sendable {
        let id: String
        /// How many titles the server counted; another count means it is out of date.
        var total = 0
        let fetchedAt: Date
        var entries: [CatalogEntry] = []
        /// Where an unfinished download goes on; nil once every title was read.
        var nextOffset: Int?

        var isComplete: Bool { nextOffset == nil }
    }

    var libraries: [Library] = []

    var entries: [CatalogEntry] { libraries.flatMap(\.entries) }
}

/// Snapshots in Caches, one file per server and account. Losing one only costs a new download.
///
/// A file is a run of parts, each its length then compressed JSON: the libraries without their
/// titles, then the titles a few hundred at a time. Coded in one go, a large library takes a gigabyte.
nonisolated struct CatalogFiles: Sendable {
    /// Part of the file name: raise it when `CatalogEntry` changes shape.
    private static let version = 3
    /// A file not written for this long belongs to a server or account no longer used.
    private static let lifetime: TimeInterval = 30 * 24 * 3600

    var directory = URL.cachesDirectory.appending(path: "LibraryCatalog", directoryHint: .isDirectory)

    func load(_ key: String) -> CatalogSnapshot? {
        guard let file = try? Data(contentsOf: url(key), options: .mappedIfSafe) else { return nil }
        var rest = file[...]
        func next<Part: Decodable>(_ type: Part.Type) throws -> Part? {
            guard rest.count >= Self.lengthSize else { return nil }
            let length = rest.prefix(Self.lengthSize).reduce(0) { $0 << 8 | Int($1) }
            rest = rest.dropFirst(Self.lengthSize)
            guard rest.count >= length else { throw CocoaError(.fileReadCorruptFile) }
            defer { rest = rest.dropFirst(length) }
            return try autoreleasepool {
                try JSONDecoder().decode(type, from: (Data(rest.prefix(length)) as NSData).decompressed(using: .lzfse) as Data)
            }
        }
        do {
            guard var libraries = try next([CatalogSnapshot.Library].self) else { return nil }
            var pool = CreditPool()
            while let titles = try next(Titles.self) {
                guard libraries.indices.contains(titles.library) else { return nil }
                libraries[titles.library].entries += titles.entries.map { entry in
                    var entry = entry
                    entry.credits = pool.share(entry.credits)
                    return entry
                }
            }
            return CatalogSnapshot(libraries: libraries)
        } catch {
            return nil
        }
    }

    func save(_ snapshot: CatalogSnapshot, key: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let unfinished = directory.appending(path: UUID().uuidString)
        try Data().write(to: unfinished)
        defer { try? FileManager.default.removeItem(at: unfinished) }
        let file = try FileHandle(forWritingTo: unfinished)
        defer { try? file.close() }
        func write(_ part: some Encodable) throws {
            try autoreleasepool {
                let data = try (JSONEncoder().encode(part) as NSData).compressed(using: .lzfse) as Data
                let length = (0..<Self.lengthSize).reversed().map { UInt8(truncatingIfNeeded: data.count >> ($0 * 8)) }
                try file.write(contentsOf: Data(length) + data)
            }
        }
        try write(snapshot.libraries.map { library in
            var library = library
            library.entries = []
            return library
        })
        for (position, library) in snapshot.libraries.enumerated() {
            for start in stride(from: 0, to: library.entries.count, by: Self.partSize) {
                try write(Titles(library: position, entries: Array(library.entries[start..<min(start + Self.partSize, library.entries.count)])))
            }
        }
        guard rename(unfinished.path, url(key).path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    private struct Titles: Codable {
        /// Its place in the first part.
        let library: Int
        let entries: [CatalogEntry]
    }

    private static let lengthSize = 4
    private static let partSize = 500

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
