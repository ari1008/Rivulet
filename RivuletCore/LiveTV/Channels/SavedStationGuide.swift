// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import CryptoKit
import Foundation

/// A source's guide as last downloaded, kept on this device: a big one takes over 100 MB and minutes of work to read
/// again, and it changes about once a day. Beside `LiveTVDiskCache`, so it goes with a removed source. Not encrypted,
/// unlike the channels: programmes carry no login.
nonisolated struct SavedStationGuide: Codable, Sendable {
    let fetchedAt: Date
    let guide: StationGuide
    /// The channels it was read for.
    let channelIds: Set<String>
    let logos: [String: URL]

    /// `address` is part of the name, so that another guide for the same source is read afresh.
    static func file(sourceId: String, address: URL, in directory: URL = LiveTVDiskCache.defaultDirectory) -> URL {
        let hash = SHA256.hash(data: Data("\(sourceId) \(address.absoluteString)".utf8))
        return directory.appending(path: "stations-" + hash.prefix(8).map { String(format: "%02x", $0) }.joined())
    }

    init(fetchedAt: Date, guide: StationGuide, channelIds: Set<String>, logos: [String: URL]) {
        self.fetchedAt = fetchedAt
        self.guide = guide
        self.channelIds = channelIds
        self.logos = logos
    }

    init?(file: URL) {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe),
              let saved = try? PropertyListDecoder().decode(Self.self, from: data) else { return nil }
        self = saved
    }

    func write(to file: URL) {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(self) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
