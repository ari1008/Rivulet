// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Gathers the followed teams' and competitions' coming matches with the channels showing them.
@MainActor
struct SportAlertPlanner {
    static let horizon: TimeInterval = 3 * 86_400
    var feed: any SportsFeed = SportsDirectory()
    var guide: BroadcastGuide = .shared

    func alerts(follows: SportFollowStore, now: Date = Date()) async -> [PlannedAlert] {
        let span = DateInterval(start: now, duration: Self.horizon)
        let teams = follows.teams, competitions = follows.competitions, feed = feed
        let events = await withTaskGroup(of: [SportEvent].self) { group in
            for team in teams {
                guard let competition = team.competition else { continue }
                group.addTask { (try? await feed.schedule(of: team, in: competition)) ?? [] }
            }
            for competition in competitions where competition.source != .guideOnly {
                group.addTask { (try? await feed.events(in: competition, during: span)) ?? [] }
            }
            var found: [String: SportEvent] = [:]
            for await events in group {
                for event in events where span.contains(event.start) { found[event.id] = event }
            }
            return Array(found.values)
        }
        var all = events
        for competition in competitions where competition.source == .guideOnly {
            all += await guide.airings(of: competition, from: now, days: Int(Self.horizon / 86_400))
        }
        let broadcasts = await guide.broadcasts(of: all, now: now)
        return SportAlerts.alerts(for: all, broadcasts: broadcasts, teamIds: Set(teams.map(\.id)), now: now)
    }
}
