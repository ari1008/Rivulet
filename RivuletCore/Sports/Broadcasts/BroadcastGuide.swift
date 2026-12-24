// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// The TV guide as Sport reads it. Going through the listings of tens of thousands of channels
/// takes seconds, so each day is read once and kept until the guide changes.
@MainActor
final class BroadcastGuide {
    struct Source {
        var channels: [UnifiedChannel] = []
        var programs: [String: [UnifiedProgram]] = [:]
        /// Changes whenever the listings do.
        var version = 0
    }

    static let shared = BroadcastGuide {
        let live = LiveTVDataStore.shared
        return Source(channels: live.channels, programs: live.epg, version: live.epgGeneration)
    }

    private let source: @MainActor () -> Source
    private let calendar: Calendar
    private var days: [Date: Task<BroadcastFinder, Never>] = [:]
    private var eventChannels: Task<EventChannels, Never>?
    private var version: Int?

    init(calendar: Calendar = .current, source: @escaping @MainActor () -> Source) {
        self.calendar = calendar
        self.source = source
    }

    /// Channels by event id, for the events the guide reaches.
    func broadcasts(of events: [SportEvent], now: Date = Date()) async -> [String: [Broadcast]] {
        let reach = DateInterval(start: now.addingTimeInterval(-86_400), duration: 9 * 86_400)
        var found: [String: [Broadcast]] = [:]
        for (day, events) in Dictionary(grouping: events.filter { reach.contains($0.start) }, by: { calendar.startOfDay(for: $0.start) }) {
            let finder = finder(for: day)
            found.merge(await Task.detached { await finder.value.broadcasts(of: events) }.value) { $1 }
        }
        let others = await unlisted(events.filter { reach.contains($0.start) }, besides: found, now: now)
        return found.merging(others) { ($0 + $1).bestFirst }
    }

    /// The channels the guide says nothing of: those of the announced broadcasters, and those named after the event.
    private func unlisted(_ events: [SportEvent], besides found: [String: [Broadcast]], now: Date) async -> [String: [Broadcast]] {
        guard !events.isEmpty else { return [:] }
        let source = currentSource()
        let channels = eventChannels ?? Task.detached { EventChannels(channels: source.channels) }
        eventChannels = channels
        return await Task.detached { await channels.value.broadcasts(of: events, besides: found, now: now) }.value
    }

    /// What the guide lists of a competition no source covers, from `start` on for a number of days.
    func airings(of competition: Competition, from start: Date, days count: Int = 1) async -> [SportEvent] {
        var found: [SportEvent] = []
        for offset in 0..<count {
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: start)) else { continue }
            let finder = finder(for: day)
            let airings = await Task.detached { await finder.value.airings(of: competition) }.value
            // One that runs past midnight belongs to the day it starts.
            found += airings.filter { calendar.isDate($0.start, inSameDayAs: day) }
        }
        return found
    }

    /// Forgets what was read from an older guide.
    private func currentSource() -> Source {
        let source = source()
        if source.version != version {
            version = source.version
            days = [:]
            eventChannels = nil
        }
        return source
    }

    private func finder(for day: Date) -> Task<BroadcastFinder, Never> {
        let source = currentSource()
        if let known = days[day] { return known }
        // An hour more: a late match can be listed under the next day.
        let span = DateInterval(start: day, duration: 25 * 3600)
        let task = Task.detached { BroadcastFinder(channels: source.channels, guide: source.programs, during: span) }
        days[day] = task
        return task
    }
}
