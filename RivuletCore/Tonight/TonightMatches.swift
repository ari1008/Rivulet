// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import Foundation

/// The evening's matches and their channels, for the Tonight page.
@MainActor
final class TonightMatches: ObservableObject {
    /// Nil until the sources have answered.
    @Published private(set) var events: [SportEvent]?
    @Published private(set) var broadcasts: [String: [Broadcast]] = [:]

    private let feed: any SportsFeed
    private let guide: BroadcastGuide

    init(feed: any SportsFeed = SportsDirectory(), guide: BroadcastGuide = .shared) {
        self.feed = feed
        self.guide = guide
    }

    func load(_ follows: SportFollowStore, now: Date = Date()) async {
        let evening = TonightPlan.evening(of: now)
        // A match under way counts too, whatever the time of day.
        let span = DateInterval(start: min(evening.start, now).addingTimeInterval(-6 * 3600), end: evening.end)
        let competitions = TonightPlan.competitions(teams: follows.teams, followed: follows.competitions)
        let found = await withTaskGroup(of: [SportEvent].self) { [feed] group in
            for competition in competitions {
                group.addTask { (try? await feed.events(in: competition, during: span)) ?? [] }
            }
            return await group.reduce(into: []) { $0 += $1 }
        }
        guard !Task.isCancelled else { return }
        events = TonightPlan.matches(found.filter(follows.cares), in: evening, isMine: follows.hasFollowedTeam)
        await findChannels()
    }

    /// The first of them being played that a channel shows.
    func onNow(at now: Date = Date()) -> LiveMatch? {
        (events ?? []).lazy.compactMap { event in
            event.liveChannel(among: self.broadcasts[event.id] ?? [], at: now).map { LiveMatch(event: event, channel: $0) }
        }.first
    }

    /// Call again when the guide changes.
    func findChannels() async {
        guard let events else { return }
        let found = await guide.broadcasts(of: events)
        guard !Task.isCancelled else { return }
        broadcasts = found
        BroadcastLog.shared.remember(found, of: events)
    }
}
