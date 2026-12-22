// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

enum IOSSportRoute: Hashable {
    case home
    case event(SportEvent)
    case team(SportTeam)
    case competition(Competition)
    case browse
    case tonight
}

extension View {
    /// The pages Sport links to. Set once on each stack that can show Sport.
    func sportDestinations() -> some View {
        navigationDestination(for: IOSSportRoute.self) { route in
            switch route {
            case .home: IOSSportView()
            case .event(let event): IOSSportEventView(event: event)
            case .team(let team): IOSSportTeamView(team: team)
            case .competition(let competition): IOSSportCompetitionView(competition: competition)
            case .browse: IOSSportBrowseView()
            case .tonight: IOSTonightView().iosPlexActionHost()
            }
        }
    }
}

/// A crest, or the sport's symbol when the source has none.
struct IOSTeamLogo: View {
    let team: SportTeam?
    var size: CGFloat = 24
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: team?.competition?.sport.systemImage ?? "sportscourt")
                    .font(.system(size: size * 0.6))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: team?.logo) {
            guard let url = team?.logo else { image = nil; return }
            image = IOSArtworkCache.shared.cachedImage(for: url)
            if image == nil { image = await IOSArtworkCache.shared.image(for: url) }
        }
    }
}

extension SportTeam {
    /// The club's color, dark enough for white text; nil when unknown.
    var tint: Color? {
        guard let color, color.count == 6, let value = UInt32(color, radix: 16) else { return nil }
        let parts = [16, 8, 0].map { Double((value >> UInt32($0)) & 0xFF) / 255 }
        let brightest = parts.max() ?? 0
        let scale = brightest > 0.65 ? 0.65 / brightest : 1
        return Color(red: parts[0] * scale, green: parts[1] * scale, blue: parts[2] * scale)
    }
}

/// When an event is, was, or how far along it stands.
struct IOSEventStatus: View {
    let event: SportEvent
    var showsDay = false

    var body: some View {
        switch event.state {
        case .live: IOSLivePill(text: event.clock ?? String(localized: "LIVE"), dot: true, style: .red)
        case .finished: Text(showsDay ? day : String(localized: "Finished"))
        case .postponed: Text("Postponed")
        case .scheduled: Text(showsDay ? "\(day) \(time)" : time)
        }
    }

    private var day: String { event.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
    private var time: String { event.hasTime ? event.start.formatted(date: .omitted, time: .shortened) : "" }
}

/// Follow, as a star that fills.
struct IOSFollowButton: View {
    let isFollowed: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isFollowed ? "star.fill" : "star").foregroundStyle(isFollowed ? AnyShapeStyle(.yellow) : AnyShapeStyle(.secondary))
        }
        .buttonStyle(.borderless)
        .sensoryFeedback(.selection, trigger: isFollowed)
        .accessibilityLabel(isFollowed ? "Unfollow" : "Follow")
    }
}

/// One line of a schedule: time, both teams and scores, and the channel.
struct IOSSportEventRow: View {
    private let loaded: SportEvent
    private let broadcasts: [Broadcast]
    private let showsDay: Bool
    @ObservedObject private var scores = ScoreGuard.shared

    init(event: SportEvent, broadcasts: [Broadcast] = [], showsDay: Bool = false) {
        (loaded, self.broadcasts, self.showsDay) = (event, broadcasts, showsDay)
    }

    private var event: SportEvent { scores.shown(loaded) }

    var body: some View {
        let channel = loaded.liveChannel(among: broadcasts, at: Date())
        HStack(spacing: 4) {
            IOSSportEventLink(event: loaded, channel: channel) { line(playing: channel) }
                .accessibilityElement(children: .combine)
            if channel != nil { IOSSportEventInfoButton(event: loaded) }
        }
        .scoreMenu(loaded)
    }

    private func line(playing channel: UnifiedChannel?) -> some View {
        HStack(spacing: 12) {
            IOSEventStatus(event: event, showsDay: showsDay)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .frame(width: 88, alignment: .leading)
            if let home = event.home, let away = event.away {
                VStack(alignment: .leading, spacing: 6) {
                    if let title = event.title { Text(title).font(.caption).foregroundStyle(.secondary) }
                    side(home)
                    side(away)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title ?? "")
                    if let stage = event.stage { Text(stage).font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            if scores.hides(loaded) { IOSHiddenScore() }
            if let broadcast = broadcasts.first(where: { $0.channel == channel }) ?? broadcasts.first {
                IOSBroadcastBadge(broadcast: broadcast, more: broadcasts.count - 1)
            }
            if channel != nil { Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.tint).accessibilityHidden(true) }
        }
        .contentShape(.rect)
    }

    private func side(_ side: SportEvent.Side) -> some View {
        HStack(spacing: 8) {
            IOSTeamLogo(team: side.team, size: 20)
            Text(side.team.shortName).lineLimit(1)
            Spacer(minLength: 4)
            if let score = side.score { Text(score).monospacedDigit() }
        }
        .fontWeight(side.isWinner ? .semibold : .regular)
        // Only a loser fades: a draw has none.
        .foregroundStyle(!side.isWinner && event.sides.contains(where: \.isWinner) ? .secondary : .primary)
    }
}

/// Stands where a hidden score would.
struct IOSHiddenScore: View {
    var body: some View {
        Image(systemName: "eye.slash").foregroundStyle(.secondary).accessibilityLabel("Score Hidden")
    }
}

extension View {
    /// Touch and hold to see one score, or to hide it again.
    @ViewBuilder
    func scoreMenu(_ event: SportEvent) -> some View {
        let scores = ScoreGuard.shared
        if scores.isOn, event.state == .live || event.state == .finished {
            contextMenu {
                if scores.hides(event) {
                    Button("Show Score", systemImage: "eye") { scores.reveal(event.id) }
                } else {
                    Button("Hide Score", systemImage: "eye.slash") { scores.hideAgain(event.id) }
                }
            }
        } else {
            self
        }
    }
}

/// The channel an event is on, with its language.
struct IOSBroadcastBadge: View {
    let broadcast: Broadcast
    var more = 0

    var body: some View {
        VStack(spacing: 2) {
            if broadcast.channel.logoURL != nil {
                IOSLiveLogo(url: broadcast.channel.logoURL).frame(width: 44, height: 20)
            } else {
                Text(broadcast.channel.name).font(.caption2).lineLimit(2).multilineTextAlignment(.center)
            }
            HStack(spacing: 3) {
                if let label = broadcast.language?.label { Text(label) }
                if more > 0 { Text("+\(more)") }
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
        }
        .frame(width: 72)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(broadcast.channel.name)
    }
}

extension BroadcastLanguage {
    var label: String? {
        switch self {
        case .french: "FR"
        case .english: "EN"
        case .other: nil
        }
    }
}
