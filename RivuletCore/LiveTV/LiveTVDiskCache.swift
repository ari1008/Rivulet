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

    private let files: SealedFiles

    nonisolated static let defaultDirectory = URL.cachesDirectory.appending(path: "LiveTV", directoryHint: .isDirectory)

    init(directory: URL = LiveTVDiskCache.defaultDirectory,
         key: @escaping @Sendable () -> SymmetricKey? = { SealedFiles.keychainKey("liveTVDiskCacheKey") }) {
        files = SealedFiles(directory: directory, key: key)
    }

    struct Lineup: Codable, Sendable {
        var channels: [UnifiedChannel] = []
        /// When each source was last read, by its id.
        var readAt: [String: Date] = [:]
        /// By source id too. Nil in what an earlier version saved.
        var folders: [String: [FolderTally]]?
        var choices: [String: FolderChoice]?
    }

    func lineup() -> Lineup { files.read(Lineup.self, "channels") ?? Lineup() }

    func save(_ lineup: Lineup) { files.write(lineup, "channels") }

    /// The saved guide, unless all of it is over.
    func guide(now: Date = Date()) -> Guide? {
        guard let saved = files.read(SavedGuide.self, "guide"), saved.through > now else { return nil }
        var programs: [String: [UnifiedProgram]] = [:]
        for part in saved.parts {
            let stations = autoreleasepool { SealedFiles.unpack([SavedGuide.Station].self, part) } ?? []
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
            autoreleasepool { SealedFiles.pack(Array(saved[start..<min(start + SavedGuide.stationsPerPart, saved.count)])) }
        }
        files.write(SavedGuide(through: end, parts: parts), "guide")
    }

    func clear() { files.clear() }
}
