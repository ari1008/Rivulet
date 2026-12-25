// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import CryptoKit
import Foundation

/// The last lineup and the coming day of its guide, kept on this device so Live TV opens with them while the
/// sources are read again: a big provider's list takes many seconds to download.
/// Encrypted with a key from the Keychain, because an IPTV stream address holds the account's password.
/// Losing any of it costs nothing but that wait.
actor LiveTVDiskCache {
    struct Guide: Sendable {
        let through: Date
        let programs: [String: [UnifiedProgram]]
    }

    /// The guide as saved: each station once, with the channels that show it, in parts small enough to
    /// write and read without a second copy of the whole guide in memory.
    private struct SavedGuide: Codable {
        struct Station: Codable {
            let channelIds: [String]
            let programs: [UnifiedProgram]
        }

        static let stationsPerPart = 200
        let through: Date
        let parts: [Data]
    }

    /// How much of the guide is worth keeping: past a day the saved one is mostly over.
    static let guideHours = 24

    private let directory: URL
    private let readKey: @Sendable () -> SymmetricKey?
    private lazy var key = readKey()

    nonisolated static let defaultDirectory = URL.cachesDirectory.appending(path: "LiveTV", directoryHint: .isDirectory)

    init(directory: URL = LiveTVDiskCache.defaultDirectory,
         key: @escaping @Sendable () -> SymmetricKey? = LiveTVDiskCache.keychainKey) {
        self.directory = directory
        readKey = key
    }

    struct Lineup: Codable, Sendable {
        var channels: [UnifiedChannel] = []
        /// When each source was last read, by its id.
        var readAt: [String: Date] = [:]
    }

    func lineup() -> Lineup { read(Lineup.self, "channels") ?? Lineup() }

    func save(_ lineup: Lineup) { write(lineup, "channels") }

    /// The saved guide, unless all of it is over.
    func guide(now: Date = Date()) -> Guide? {
        guard let saved = read(SavedGuide.self, "guide"), saved.through > now else { return nil }
        var programs: [String: [UnifiedProgram]] = [:]
        for part in saved.parts {
            let stations = autoreleasepool { Self.unpack([SavedGuide.Station].self, part) } ?? []
            for station in stations {
                for id in station.channelIds {
                    programs[id] = station.programs.map { $0.channelId == id ? $0 : $0.moved(to: id) }
                }
            }
        }
        return Guide(through: saved.through, programs: programs)
    }

    /// Keeps what is on now and in the next `guideHours`, for `channelIds`.
    func save(guide: [String: [UnifiedProgram]], through: Date, for channelIds: Set<String>, now: Date = Date()) {
        let end = min(through, now.addingTimeInterval(Double(Self.guideHours) * 3600))
        var stations: [[ObjectIdentifier]: (channelIds: [String], programs: [UnifiedProgram])] = [:]
        for (id, programs) in guide where channelIds.contains(id) {
            let kept = programs.filter { $0.endTime > now && $0.startTime < end }
            guard !kept.isEmpty else { continue }
            stations[kept.map(\.detailsID), default: ([], kept)].channelIds.append(id)
        }
        let saved = stations.values.map { SavedGuide.Station(channelIds: $0.channelIds, programs: $0.programs) }
        let parts = stride(from: 0, to: saved.count, by: SavedGuide.stationsPerPart).compactMap { start in
            autoreleasepool { Self.pack(Array(saved[start..<min(start + SavedGuide.stationsPerPart, saved.count)])) }
        }
        write(SavedGuide(through: end, parts: parts), "guide")
    }

    func clear() { try? FileManager.default.removeItem(at: directory) }

    // MARK: Files

    private func file(_ name: String) -> URL { directory.appending(path: name) }

    private func read<Value: Decodable>(_ type: Value.Type, _ name: String) -> Value? {
        guard let sealed = try? Data(contentsOf: file(name)), let key else { return nil }
        guard let box = try? AES.GCM.SealedBox(combined: sealed),
              let packed = try? AES.GCM.open(box, using: key) else { return nil }
        return Self.unpack(type, packed)
    }

    private static func unpack<Value: Decodable>(_ type: Value.Type, _ packed: Data) -> Value? {
        guard let json = try? (packed as NSData).decompressed(using: .lz4) else { return nil }
        return try? JSONDecoder().decode(type, from: json as Data)
    }

    private static func pack(_ value: some Encodable) -> Data? {
        guard let json = try? JSONEncoder().encode(value) else { return nil }
        return try? (json as NSData).compressed(using: .lz4) as Data
    }

    private func write(_ value: some Encodable, _ name: String) {
        guard let key, let packed = Self.pack(value),
              let sealed = try? AES.GCM.seal(packed, using: key).combined else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? sealed.write(to: file(name), options: .atomic)
    }

    /// Made on first use. Nil when the Keychain won't keep it: then nothing is saved.
    private static func keychainKey() -> SymmetricKey? {
        let name = "liveTVDiskCacheKey"
        if let saved = KeychainHelper.get(name).flatMap({ Data(base64Encoded: $0) }), saved.count == 32 {
            return SymmetricKey(data: saved)
        }
        let key = SymmetricKey(size: .bits256)
        let text = key.withUnsafeBytes { Data($0).base64EncodedString() }
        return KeychainHelper.set(text, forKey: name) ? key : nil
    }
}
