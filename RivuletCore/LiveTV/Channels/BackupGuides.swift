// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import Foundation

/// An XMLTV guide the user added on top of their sources. It only fills channels the
/// sources' own guides leave empty.
nonisolated struct BackupGuide: Codable, Hashable, Identifiable, Sendable {
    let name: String
    let url: URL
    var id: String { url.absoluteString }

    /// Guides offered by name, so nobody has to find an address.
    static let suggestions = [
        BackupGuide(name: "XMLTV France", url: URL(string: "https://xmltvfr.fr/xmltv/xmltv_fr.xml.gz")!),
    ]
}

/// The user's backup guides, in the order they are tried. Kept in the Keychain: a provider's
/// guide address usually holds a username and password.
@MainActor
final class BackupGuideList: ObservableObject {
    static let shared = BackupGuideList()

    @Published private(set) var guides: [BackupGuide]

    private let read: () -> String?
    private let write: (String?) -> Void

    init(read: @escaping () -> String? = { KeychainHelper.get(BackupGuideList.key) },
         write: @escaping (String?) -> Void = BackupGuideList.save) {
        self.read = read
        self.write = write
        guides = read().flatMap { try? JSONDecoder().decode([BackupGuide].self, from: Data($0.utf8)) } ?? []
    }

    /// Adding an address again renames it in place.
    func add(_ guide: BackupGuide) {
        if let index = guides.firstIndex(where: { $0.id == guide.id }) {
            guides[index] = guide
        } else {
            guides.append(guide)
        }
        persist()
    }

    func remove(_ guide: BackupGuide) {
        guides.removeAll { $0.id == guide.id }
        persist()
    }

    private func persist() {
        guard !guides.isEmpty, let data = try? JSONEncoder().encode(guides) else { return write(nil) }
        write(String(decoding: data, as: UTF8.self))
    }

    private nonisolated static let key = "liveTVBackupGuides"

    private static func save(_ value: String?) {
        if let value { _ = KeychainHelper.set(value, forKey: key) } else { _ = KeychainHelper.delete(key) }
    }
}

/// Reads backup guides for the channels that need them. Each guide is fetched at most once
/// every `cacheDuration`, or sooner when a channel appears that the last read did not look for.
actor BackupGuideReader {
    static let shared = BackupGuideReader()

    typealias Fetch = @Sendable (URL, XMLTVParser.GuideFilter) async throws -> XMLTVParser.ParseResult

    /// What reading the guides gave: listings by channel, and the guides that failed.
    struct Reading: Sendable {
        var listings: [String: [UnifiedProgram]] = [:]
        var failures: [(guide: BackupGuide, error: any Error)] = []
    }

    private struct Cached {
        let fetchedAt: Date
        let channelIds: Set<String>
        let listings: [String: [UnifiedProgram]]
    }

    private static let cacheDuration: TimeInterval = 6 * 3600
    private static let retryDelay: TimeInterval = 5 * 60

    private let fetch: Fetch
    private var cache: [String: Cached] = [:]
    private var failedAt: [String: Date] = [:]

    init(fetch: @escaping Fetch = { try await XMLTVParser().parse(from: $0, filter: $1) }) {
        self.fetch = fetch
    }

    /// Listings between `start` and `end` for `channels`. Later guides only see what earlier ones left empty.
    func read(_ guides: [BackupGuide], for channels: [UnifiedChannel], from start: Date, to end: Date,
              now: Date = Date()) async -> Reading {
        var reading = Reading()
        var remaining = channels
        for guide in guides where !remaining.isEmpty {
            do {
                let listings = try await listings(of: guide, for: remaining, now: now)
                for channel in remaining {
                    let shown = (listings[channel.id] ?? []).filter { $0.endTime > start && $0.startTime < end }
                    if !shown.isEmpty { reading.listings[channel.id] = shown }
                }
                // A channel this guide knows is settled, even with nothing on in this window.
                remaining.removeAll { listings[$0.id] != nil }
            } catch is CancellationError {
                return reading
            } catch {
                reading.failures.append((guide, error))
            }
        }
        return reading
    }

    func discardCache() {
        cache = [:]
        failedAt = [:]
    }

    private func listings(of guide: BackupGuide, for channels: [UnifiedChannel],
                          now: Date) async throws -> [String: [UnifiedProgram]] {
        let ids = Set(channels.map(\.id))
        if let cached = cache[guide.id], now.timeIntervalSince(cached.fetchedAt) < Self.cacheDuration,
           ids.isSubset(of: cached.channelIds) {
            return cached.listings
        }
        if let failed = failedAt[guide.id], now.timeIntervalSince(failed) < Self.retryDelay {
            return cache[guide.id]?.listings ?? [:]
        }
        let candidates = Dictionary(channels.map { ($0.id, [$0.tvgId, ChannelName.resolvingLabel($0.name, folder: $0.groupTitle)].compactMap(\.self)) },
                                    uniquingKeysWith: { first, _ in first })
        let result: XMLTVParser.ParseResult
        do {
            result = try await fetch(guide.url, .init(candidates: candidates, notBefore: now.addingTimeInterval(-LiveTVDataStore.epgLookback)))
        } catch {
            failedAt[guide.id] = now
            throw error
        }
        let listings = result.guideIds(for: candidates).reduce(into: [String: [UnifiedProgram]]()) { found, match in
            guard let programs = result.programs[match.value], !programs.isEmpty else { return }
            found[match.key] = programs.map { $0.toUnifiedProgram(unifiedChannelId: match.key) }
        }
        failedAt[guide.id] = nil
        cache[guide.id] = Cached(fetchedAt: now, channelIds: ids, listings: listings)
        return listings
    }
}
