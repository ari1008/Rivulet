// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// A folder of an IPTV source: the category the provider files its channels under.
/// Two sources may use one title, so a folder belongs to its source.
nonisolated struct ChannelFolder: Hashable, Codable, Identifiable, Sendable {
    let sourceId: String
    let title: String
    var id: Self { self }
}

/// Every source's folders, in the source's own order, with the channels in each.
nonisolated struct ChannelCatalog: Sendable {
    struct Source: Identifiable, Sendable {
        let id: String
        let name: String
        let folders: [ChannelFolder]
    }

    let sources: [Source]
    let channels: [UnifiedChannel]
    private let channelsByFolder: [ChannelFolder: [UnifiedChannel]]
    /// Where each is in `channels`: a second copy of a subscription's took 37 MB.
    private let places: [String: Int]

    static let empty = ChannelCatalog(channels: [], sourceNames: [])

    /// `sourceNames` sets the sources' order.
    init(channels: [UnifiedChannel], sourceNames: [(id: String, name: String)]) {
        self.channels = channels
        places = Dictionary(channels.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        let bySource = Dictionary(grouping: channels, by: \.sourceId)
        channelsByFolder = Dictionary(grouping: channels.lazy.compactMap { channel in
            LiveGroupOrder.trimmed(channel.groupTitle).map { (ChannelFolder(sourceId: channel.sourceId, title: $0), channel) }
        }, by: \.0).mapValues { $0.map(\.1) }
        sources = sourceNames.compactMap { source in
            guard let channels = bySource[source.id] else { return nil }
            let folders = LiveGroupOrder.titles(in: channels).map { ChannelFolder(sourceId: source.id, title: $0) }
            return Source(id: source.id, name: source.name, folders: folders)
        }
    }

    func channels(in folder: ChannelFolder) -> [UnifiedChannel] { channelsByFolder[folder] ?? [] }

    /// The channels still in the lineup, in the order given.
    func channels(withIds ids: [String]) -> [UnifiedChannel] { ids.compactMap { places[$0].map { channels[$0] } } }

    /// Sources with only the folders whose title contains `query`, ignoring case and accents.
    func sources(matching query: String) -> [Source] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return sources }
        return sources.compactMap { source in
            let folders = source.folders.filter { $0.title.localizedStandardContains(query) }
            return folders.isEmpty ? nil : Source(id: source.id, name: source.name, folders: folders)
        }
    }
}
