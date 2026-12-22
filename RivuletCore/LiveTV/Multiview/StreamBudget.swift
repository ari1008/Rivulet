// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// An IPTV subscription allows a number of streams at a time. One more is refused, or stops
/// another one, so the viewer is told before it is started.
nonisolated struct StreamShortage: Equatable, Identifiable {
    let channel: UnifiedChannel
    let sourceName: String
    let limit: Int

    var id: String { channel.id }

    static var title: String { String(localized: "No Stream Left") }

    var message: String {
        String(localized: "\(sourceName) allows \(limit) streams at a time, and all are in use. Starting \(channel.name) may stop another one.")
    }

    /// Whether `channel` goes over its source's limit. `running` holds the source of every open stream.
    static func check(adding channel: UnifiedChannel, running: [String], limit: Int?, sourceName: String) -> StreamShortage? {
        guard let limit, limit > 0, running.count(where: { $0 == channel.sourceId }) >= limit else { return nil }
        return StreamShortage(channel: channel, sourceName: sourceName, limit: limit)
    }

    /// Whether two channels can ever play together. `limits` holds one entry per source, nil or 0 when it does not say.
    static func allowsMultiview(limits: [Int?]) -> Bool { limits.count != 1 || limits[0] != 1 }
}

extension LiveTVDataStore {
    /// What stands in the way of one more stream beside `watching`. Recordings on this device count too.
    func shortage(adding channel: UnifiedChannel, watching: [UnifiedChannel]) async -> StreamShortage? {
        guard let limit = await streamLimit(ofSource: channel.sourceId) else { return nil }
        let name = sources.first { $0.id == channel.sourceId }?.displayName ?? ""
        return StreamShortage.check(adding: channel, running: watching.map(\.sourceId) + DeviceRecorder.shared.runningSources,
                                    limit: limit, sourceName: name)
    }
}

extension DeviceRecorder {
    /// The source of each recording in progress on this device.
    var runningSources: [String] {
        let running = Set(recordings.filter { $0.status == .recording }.map(\.planId))
        let channels = plans.filter { running.contains($0.id) }.map(\.channelId)
        let sources = Dictionary(LiveTVDataStore.shared.channels.map { ($0.id, $0.sourceId) }, uniquingKeysWith: { first, _ in first })
        return channels.compactMap { sources[$0] }
    }
}
