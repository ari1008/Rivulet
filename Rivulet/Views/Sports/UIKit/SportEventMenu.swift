// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import UIKit

/// What a match offers beside its live channel: its other channels, its score, and what to follow.
@MainActor
enum SportEventMenu {
    /// Channels past these are copies of little use, and the menu must fit the screen.
    private static let channelLimit = 6

    /// Where a choice leads.
    struct Handlers {
        var play: (UnifiedChannel) -> Void
        var playReplay: (ChannelReplay) -> Void

        init(playing event: SportEvent, from host: UIViewController) {
            play = { [weak host] channel in
                if let host { LivePlayerPresenter.play(channel, from: host) }
            }
            playReplay = { [weak host] replay in
                // Once seen, the result is no secret any more.
                if let host { ReplayPlayerViewController.present(replay, from: host) { ScoreGuard.shared.reveal(event.id) } }
            }
        }
    }

    static func make(for event: SportEvent, broadcasts: [Broadcast], replays: [ChannelReplay], sourceFrame: CGRect?,
                     handlers: Handlers, openPage: @escaping () -> Void) -> UIViewController {
        let details = TileMenuAction(title: "Match Details", systemImage: "list.bullet.rectangle", handler: openPage)
        return TileMenuPopupViewController(
            sections: [[details]] + actions(for: event, broadcasts: broadcasts, replays: replays, handlers: handlers),
            sourceFrame: sourceFrame,
            header: header(event, broadcasts))
    }

    static func actions(for event: SportEvent, broadcasts: [Broadcast], replays: [ChannelReplay],
                        handlers: Handlers) -> [[TileMenuAction]] {
        [watch(event, broadcasts, handlers.play), watchAgain(event, replays, handlers.playReplay), score(event), follow(event)]
            .filter { !$0.isEmpty }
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
