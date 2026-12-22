// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Gathers the followed teams' and competitions' coming matches with the channels showing them.
@MainActor
struct SportAlertPlanner {
    static let horizon: TimeInterval = 3 * 86_400
    var feed: any SportsFeed = SportsDirectory()

    func alerts(follows: SportFollowStore, channels: [UnifiedChannel], guide: [String: [UnifiedProgram]],
                now: Date = Date()) async -> [PlannedAlert] {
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
        let guideOnly = competitions.filter { $0.source == .guideOnly }, teamIds = Set(teams.map(\.id))
        return await Task.detached {
            let finder = BroadcastFinder(channels: channels, guide: guide, during: span)
            let all = events + guideOnly.flatMap(finder.airings(of:))
            return SportAlerts.alerts(for: all, broadcasts: finder.broadcasts(of: all), teamIds: teamIds, now: now)
        }.value
    }
}
