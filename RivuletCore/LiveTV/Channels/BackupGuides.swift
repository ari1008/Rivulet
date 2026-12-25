// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import Foundation

/// An XMLTV guide read on top of the sources', added by the user or one of `FreeGuides`. It fills
/// what the sources' own guides leave empty.
nonisolated struct BackupGuide: Codable, Hashable, Identifiable, Sendable {
    let name: String
    let url: URL
    /// The only country whose channels the guide serves (`FreeGuides`); nil for a guide the user added.
    var country: String? = nil
    var id: String { url.absoluteString }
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
    static let shared = BackupGuideReader(directory: LiveTVDiskCache.defaultDirectory)

    typealias Fetch = @Sendable (URL, XMLTVParser.GuideFilter) async throws -> XMLTVParser.ParseResult

    /// What reading the guides gave: listings by channel, and the guides that failed.
    struct Reading: Sendable {
        var listings: [String: [UnifiedProgram]] = [:]
        var failures: [(guide: BackupGuide, error: any Error)] = []
    }

    private static let cacheDuration: TimeInterval = 6 * 3600
    private static let retryDelay: TimeInterval = 5 * 60

    private let fetch: Fetch
    private var cache: [String: SavedStationGuide] = [:]
    /// Where the guides wait for the next launch; nil keeps them in memory only.
    private let directory: URL?
    private var lookedOnDisk: Set<String> = []
    private var failedAt: [String: Date] = [:]
    /// Each channel's country, by id: reading a name takes a while, and a lineup can hold 50,000.
    private var countries: [String: String?] = [:]

    init(directory: URL? = nil, fetch: @escaping Fetch = BackupGuideReader.fetch) {
        self.directory = directory
        self.fetch = fetch
    }

    private static let fetch: Fetch = { url, filter in
        guard FreeGuideFiles.keeps(url) else { return try await XMLTVParser().parse(from: url, filter: filter) }
        return try await XMLTVParser().parse(data: FreeGuideFiles.data(from: url), filter: filter)
    }

    /// Listings between `start` and `end` for the channels in `needing`. Later guides only see the channels earlier
    /// ones do not know. A guide is read for all of `channels`, so that needing others later does not fetch it again.
    func read(_ guides: [BackupGuide], for channels: [UnifiedChannel], needing: Set<String>? = nil,
              from start: Date, to end: Date, now: Date = Date()) async -> Reading {
        var reading = Reading()
        var remaining = channels
        for guide in guides where !remaining.isEmpty {
            let served = guide.country.map { country in remaining.filter { self.country(of: $0) == country } } ?? remaining
            let wanted = served.map(\.id).filter { needing?.contains($0) ?? true }
            guard !wanted.isEmpty else { continue }
            do {
                guard let stations = try await stations(of: guide, for: served, now: now) else { continue }
                reading.listings.merge(stations.listings(for: wanted, from: start, to: end)) { own, _ in own }
                // A channel this guide knows is settled, even with nothing on in this window.
                remaining.removeAll { stations.covers($0.id) }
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
        countries = [:]
    }

    /// A channel nothing files under a country is taken for one of the viewer's own.
    private func country(of channel: UnifiedChannel) -> String? {
        if let known = countries[channel.id] { return known }
        let country = ChannelName.country(of: channel) ?? CountryLineup.homeCountries().first
        countries[channel.id] = .some(country)
        return country
    }

    /// Nil while a guide that failed waits for its retry, with nothing read before.
    private func stations(of guide: BackupGuide, for channels: [UnifiedChannel],
                          now: Date) async throws -> StationGuide? {
        let ids = Set(channels.map(\.id))
        let file = directory.map { SavedStationGuide.file(sourceId: guide.id, address: guide.url, in: $0) }
        if let file, lookedOnDisk.insert(guide.id).inserted, cache[guide.id] == nil {
            cache[guide.id] = SavedStationGuide(file: file)
        }
        if let cached = cache[guide.id], now.timeIntervalSince(cached.fetchedAt) < Self.cacheDuration,
           ids.isSubset(of: cached.channelIds) {
            return cached.guide
        }
        if let failed = failedAt[guide.id], now.timeIntervalSince(failed) < Self.retryDelay {
            return cache[guide.id]?.guide
        }
        let candidates = Dictionary(channels.map { ($0.id, Self.candidates(for: $0, country: guide.country)) },
                                    uniquingKeysWith: { first, _ in first })
        let result: XMLTVParser.ParseResult
        do {
            result = try await fetch(guide.url, .init(candidates: candidates, notBefore: now.addingTimeInterval(-LiveTVDataStore.epgLookback)))
        } catch {
            failedAt[guide.id] = now
            throw error
        }
        let stations = StationGuide(result, candidates: candidates)
        failedAt[guide.id] = nil
        let saved = SavedStationGuide(fetchedAt: now, guide: stations, channelIds: ids, logos: [:])
        cache[guide.id] = saved
        if let file, !stations.isEmpty { Task.detached(priority: .utility) { saved.write(to: file) } }
        return stations
    }

    /// The names to look a channel up by. `country`, when known, goes on a name that carries none ("us|ESPN").
    private static func candidates(for channel: UnifiedChannel, country: String?) -> [String] {
        let label = ChannelName.resolvingLabel(channel.providerName, folder: channel.groupTitle)
        let name = country.map { ChannelName.filing(label, under: $0, isKnown: ChannelName.country(of: channel) == $0) }
        return [channel.tvgId, name ?? label].compactMap(\.self)
    }
}
