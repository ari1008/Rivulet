// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import Foundation

/// One day of sport: every competition's events, and the channels showing them.
@MainActor
final class SportsHub: ObservableObject {
    struct Section: Identifiable {
        let competition: Competition
        let events: [SportEvent]
        var id: String { competition.id }
    }

    @Published private(set) var day: Date
    @Published private(set) var events: [String: [SportEvent]] = [:]
    @Published private(set) var broadcasts: [String: [Broadcast]] = [:]
    @Published private(set) var isLoading = false
    /// Competitions whose source did not answer.
    @Published private(set) var failed: Set<String> = []

    private let feed: any SportsFeed
    private let guide: @MainActor () -> (channels: [UnifiedChannel], programs: [String: [UnifiedProgram]])
    private let calendar: Calendar

    init(feed: any SportsFeed = SportsDirectory(), calendar: Calendar = .current, day: Date = Date(),
         guide: @escaping @MainActor () -> (channels: [UnifiedChannel], programs: [String: [UnifiedProgram]]) = {
             (LiveTVDataStore.shared.channels, LiveTVDataStore.shared.epg)
         }) {
        self.feed = feed
        self.guide = guide
        self.calendar = calendar
        self.day = calendar.startOfDay(for: day)
    }

    private var span: DateInterval { calendar.dateInterval(of: .day, for: day)! }

    // MARK: Loading

    /// Shows `day`. Competitions appear as their sources answer; some take several seconds.
    func show(_ day: Date) async {
        let day = calendar.startOfDay(for: day)
        if day != self.day {
            self.day = day
            events = [:]
            broadcasts = [:]
        }
        await load(Competition.all)
    }

    /// Asks again for the competitions with something on now or about to start.
    func refreshLive(now: Date = Date()) async {
        let soon = now.addingTimeInterval(600)
        let moving = Competition.all.filter { competition in
            events[competition.id]?.contains { $0.state == .live || ($0.state == .scheduled && $0.start < soon) } ?? false
        }
        await load(moving)
    }

    private func load(_ competitions: [Competition]) async {
        guard !competitions.isEmpty else { return }
        let day = day, span = span
        isLoading = true
        await withTaskGroup(of: (Competition, [SportEvent]?).self) { group in
            for competition in competitions where competition.source != .guideOnly {
                group.addTask { [feed] in (competition, try? await feed.events(in: competition, during: span)) }
            }
            for await (competition, found) in group where day == self.day && !Task.isCancelled {
                if let found {
                    events[competition.id] = found
                    failed.remove(competition.id)
                } else {
                    failed.insert(competition.id)
                }
            }
        }
        // Another day was picked meanwhile: that load owns the state now.
        guard day == self.day else { return }
        isLoading = false
        await findBroadcasts()
    }

    /// Matches the day with the TV guide. Call again when the guide changes.
    func findBroadcasts() async {
        let day = day, span = span, all = events.values.flatMap { $0 }
        let (channels, programs) = guide()
        let (found, airings) = await Task.detached {
            let finder = BroadcastFinder(channels: channels, guide: programs, during: span)
            let guideOnly = Competition.all.filter { $0.source == .guideOnly }
            let airings = Dictionary(uniqueKeysWithValues: guideOnly.map { ($0.id, finder.airings(of: $0)) })
            return (finder.broadcasts(of: all + airings.values.flatMap { $0 }), airings)
        }.value
        guard day == self.day else { return }
        broadcasts = found
        events.merge(airings) { $1 }
        BroadcastLog.shared.remember(found, of: all)
    }

    // MARK: What to show

    /// The followed teams' events, then the live ones in followed competitions.
    func highlights(_ follows: SportFollowStore) -> [SportEvent] {
        let all = Competition.all.flatMap { events[$0.id] ?? [] }
        let mine = all.filter(follows.hasFollowedTeam)
        let live = all.filter { $0.state == .live && !follows.hasFollowedTeam($0) && follows.cares(about: $0) }
        return Self.ordered(mine) + Self.ordered(live)
    }

    /// Followed competitions first, then the catalog's order. `sport` nil shows all.
    func sections(sport: Sport?, follows: SportFollowStore) -> [Section] {
        let shown = Competition.all.filter { sport == nil || $0.sport == sport }
        let ordered = shown.filter(follows.follows) + shown.filter { !follows.follows($0) }
        return ordered.compactMap { competition in
            guard let events = events[competition.id], !events.isEmpty else { return nil }
            return Section(competition: competition, events: Self.ordered(events))
        }
    }

    /// Live first, then by time.
    private static func ordered(_ events: [SportEvent]) -> [SportEvent] {
        events.sorted { a, b in
            if (a.state == .live) != (b.state == .live) { return a.state == .live }
            return (a.start, a.id) < (b.start, b.id)
        }
    }
}
