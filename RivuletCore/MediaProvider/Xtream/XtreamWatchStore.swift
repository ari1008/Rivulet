// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import Synchronization

/// What someone has watched of the films and series of their subscriptions. A panel keeps none of it,
/// so it is kept here, for each person sharing the app. It stays on this device.
nonisolated struct XtreamWatchState: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        var position: TimeInterval = 0
        var duration: TimeInterval?
        var isPlayed = false
        var viewedAt: Date?
    }

    /// By the item's full id.
    var entries: [String: Entry] = [:]
    /// Continue Watching: a film under way, or the episode a series is at, by the film or series.
    var underWay: [String: MediaItem] = [:]

    static func key(_ ref: MediaItemRef) -> String { "\(ref.providerID)|\(ref.itemID)" }
    /// A series has one card, whichever episode it is at.
    private static func card(_ item: MediaItem) -> String { key(item.grandparentRef ?? item.ref) }

    func entry(_ ref: MediaItemRef) -> Entry { entries[Self.key(ref)] ?? Entry() }

    mutating func watched(_ item: MediaItem, to position: TimeInterval, of duration: TimeInterval?, at now: Date) {
        // Barely begun is not begun; without a length, any position is worth keeping.
        let started = duration == nil
            ? position > 60 : WatchProgressPolicy.hasResumePoint(offsetSeconds: position, runtimeSeconds: duration)
        var entry = entry(item.ref)
        // Some panels give no length, so the end credits of what was just marked watched look like a new viewing.
        if duration == nil, entry.isPlayed, let last = entry.viewedAt, now.timeIntervalSince(last) < 60 {
            entries[Self.key(item.ref)]?.viewedAt = now
            return
        }
        entry.position = started ? position : 0
        entry.duration = duration ?? entry.duration
        entry.viewedAt = now
        entries[Self.key(item.ref)] = entry
        if started { underWay[Self.card(item)] = item } else if item.kind == .movie { underWay[Self.card(item)] = nil }
    }

    /// `next` is the episode that follows, which takes the series' card.
    mutating func played(_ items: [MediaItem], next: MediaItem?, at now: Date) {
        for item in items {
            let duration = entry(item.ref).duration ?? item.runtime
            entries[Self.key(item.ref)] = Entry(duration: duration, isPlayed: true, viewedAt: now)
        }
        guard let last = items.last else { return }
        underWay[Self.card(last)] = next
        if let next { entries[Self.key(next.ref), default: Entry()].viewedAt = now }
    }

    mutating func unplayed(_ items: [MediaItem]) {
        for item in items {
            entries[Self.key(item.ref)] = nil
            if underWay[Self.card(item)]?.ref == item.ref { underWay[Self.card(item)] = nil }
        }
    }

    mutating func forgetCard(_ item: MediaItem) {
        entries[Self.key(item.ref)]?.position = 0
        underWay[Self.card(item)] = nil
    }

    /// `item` with what is known of it here.
    func applied(to item: MediaItem) -> MediaItem {
        let entry = entry(item.ref)
        var item = item
        item.userState = MediaUserState(isPlayed: entry.isPlayed, viewOffset: entry.position, isFavorite: false,
                                        lastViewedAt: entry.viewedAt)
        return item
    }

    /// One server's cards of one kind, the last watched first.
    func continueWatching(_ providerID: String, _ kind: MediaKind) -> [MediaItem] {
        underWay.values.filter { $0.ref.providerID == providerID && $0.kind == kind }.map(applied)
            .sorted { ($0.userState.lastViewedAt ?? .distantPast) > ($1.userState.lastViewedAt ?? .distantPast) }
    }

    /// The ids of one server's watched titles.
    func playedIDs(_ providerID: String) -> Set<String> {
        let prefix = "\(providerID)|"
        return Set(entries.lazy.filter { $0.value.isPlayed && $0.key.hasPrefix(prefix) }.map { String($0.key.dropFirst(prefix.count)) })
    }
}

/// `XtreamWatchState` of the person now using the app, saved as it changes.
nonisolated final class XtreamWatchStore: Sendable {
    static let shared = XtreamWatchStore()
    static let storageKey = "iptvWatchState"

    private let held = Mutex<(key: String, state: XtreamWatchState)?>(nil)
    nonisolated(unsafe) private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var state: XtreamWatchState { held.withLock { load(&$0).state } }

    func change(_ change: (inout XtreamWatchState) -> Void) {
        held.withLock { held in
            var (key, state) = load(&held)
            change(&state)
            held = (key, state)
            if let data = try? JSONEncoder().encode(state) { defaults.set(data, forKey: key) }
        }
    }

    /// Reads the saved state again when someone else took over the app.
    private func load(_ held: inout (key: String, state: XtreamWatchState)?) -> (key: String, state: XtreamWatchState) {
        let key = ViewerKeys.current(Self.storageKey, in: defaults)
        if let held, held.key == key { return held }
        let state = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(XtreamWatchState.self, from: $0) }
        let loaded = (key, state ?? XtreamWatchState())
        held = loaded
        return loaded
    }
}
