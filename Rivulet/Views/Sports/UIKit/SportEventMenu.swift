// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import UIKit

/// What a match offers beside its live channel: its other channels, its score, and what to follow.
@MainActor
enum SportEventMenu {
    /// Channels past these are copies of little use, and the menu must fit the screen.
    private static let channelLimit = 6

    static func make(for event: SportEvent, broadcasts: [Broadcast], replays: [ChannelReplay], sourceFrame: CGRect?,
                     play: @escaping (UnifiedChannel) -> Void,
                     playReplay: @escaping (ChannelReplay) -> Void) -> UIViewController {
        TileMenuPopupViewController(
            sections: [watch(event, broadcasts, play), watchAgain(event, replays, playReplay), score(event), follow(event)].filter { !$0.isEmpty },
            sourceFrame: sourceFrame,
            header: header(event, broadcasts))
    }

    private static func header(_ event: SportEvent, _ broadcasts: [Broadcast]) -> TileMenuHeader {
        let start = event.start.formatted(event.hasTime ? .dateTime.weekday(.wide).day().month().hour().minute()
                                                        : .dateTime.weekday(.wide).day().month())
        let summary: String? = switch event.state {
        case .scheduled where broadcasts.isEmpty: String(localized: "No channel in your guide names this event yet.")
        case .scheduled:
            broadcasts.prefix(channelLimit).map { "\(ChannelName.title(of: $0.channel.name)) · \($0.program.timeRange)" }.joined(separator: "\n")
        case .live where broadcasts.isEmpty: String(localized: "No channel in your guide names this event yet.")
        case .live, .finished, .postponed: nil
        }
        return TileMenuHeader(title: event.name, detail: [event.competition?.name, start].compactMap(\.self).joined(separator: " · "),
                              summary: summary)
    }

    private static func watch(_ event: SportEvent, _ broadcasts: [Broadcast],
                              _ play: @escaping (UnifiedChannel) -> Void) -> [TileMenuAction] {
        guard event.state == .live else { return [] }
        return broadcasts.worthWatching(at: Date()).prefix(channelLimit).map { broadcast in
            TileMenuAction(title: "Watch \(ChannelName.title(of: broadcast.channel.name))", systemImage: "play.fill") {
                play(broadcast.channel)
            }
        }
    }

    private static func watchAgain(_ event: SportEvent, _ replays: [ChannelReplay],
                                   _ play: @escaping (ChannelReplay) -> Void) -> [TileMenuAction] {
        replays.prefix(channelLimit).map { replay in
            let channel = ChannelName.title(of: replay.channel.name)
            return TileMenuAction(title: event.state == .live ? "From the Start on \(channel)" : "Watch Again on \(channel)",
                                  systemImage: "backward.end.fill") { play(replay) }
        }
    }

    private static func score(_ event: SportEvent) -> [TileMenuAction] {
        let scores = ScoreGuard.shared
        var actions: [TileMenuAction] = []
        if scores.isOn, event.state == .live || event.state == .finished {
            actions.append(scores.hides(event)
                ? TileMenuAction(title: "Show Score", systemImage: "eye") { scores.reveal(event.id) }
                : TileMenuAction(title: "Hide Score", systemImage: "eye.slash") { scores.hideAgain(event.id) })
        }
        actions.append(TileMenuAction(title: scores.isOn ? "Show All Scores" : "Hide All Scores",
                                      systemImage: scores.isOn ? "eye" : "eye.slash") { scores.isOn.toggle() })
        return actions
    }

    private static func follow(_ event: SportEvent) -> [TileMenuAction] {
        let follows = SportFollowStore.shared
        // Players and drivers have no page of matches to follow.
        let hasTeams = !event.isRace && event.competition?.sport != .tennis
        let teams = hasTeams ? event.sides.map(\.team) : []
        return teams.map { team in
            action(team.shortName, isFollowed: follows.follows(team)) { follows.toggle(team) }
        } + [event.competition].compactMap(\.self).map { competition in
            action(competition.name, isFollowed: follows.follows(competition)) { follows.toggle(competition) }
        }
    }

    private static func action(_ name: String, isFollowed: Bool, toggle: @escaping () -> Void) -> TileMenuAction {
        TileMenuAction(title: isFollowed ? "Unfollow \(name)" : "Follow \(name)", systemImage: isFollowed ? "star.slash" : "star",
                       handler: toggle)
    }
}
