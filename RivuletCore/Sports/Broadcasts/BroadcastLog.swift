// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Which channels showed an event, kept for a week. A guide forgets what has aired,
/// and a replay needs the channel and the programme's hours.
@MainActor
final class BroadcastLog {
    static let shared = BroadcastLog()
    nonisolated static let storageKey = "sportBroadcastLog"
    private static let lifetime: TimeInterval = 8 * 86_400

    nonisolated struct Entry: Codable, Equatable, Sendable {
        let channelIds: [String]
        let start: Date
        let end: Date
    }

    private var entries: [String: Entry]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        entries = defaults.data(forKey: Self.storageKey).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    func entry(for eventId: String) -> Entry? { entries[eventId] }

    func remember(_ broadcasts: [String: [Broadcast]], of events: [SportEvent], now: Date = Date()) {
        var updated = entries.filter { now.timeIntervalSince($0.value.end) < Self.lifetime }
        for event in events {
            // A distant schedule can still change.
            guard let shown = broadcasts[event.id], event.start < now.addingTimeInterval(86_400),
                  let start = shown.map(\.program.startTime).min(), let end = shown.map(\.program.endTime).max() else { continue }
            updated[event.id] = Entry(channelIds: shown.map(\.channel.id), start: start, end: end)
        }
        guard updated != entries else { return }
        entries = updated
        defaults.set(try? JSONEncoder().encode(updated), forKey: Self.storageKey)
    }
}
