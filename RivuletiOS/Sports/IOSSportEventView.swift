// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// One match or race: score, where to watch it live or again, what happened.
struct IOSSportEventView: View {
    @State private var loaded: SportEvent
    @ObservedObject private var scores = ScoreGuard.shared
    @ObservedObject private var liveScores = IOSLiveScores.shared
    @ObservedObject private var liveTV = LiveTVDataStore.shared
    @EnvironmentObject private var playback: IOSPlaybackController
    @State private var recap = EventRecap()
    /// Nil until the guide has been searched.
    @State private var broadcasts: [Broadcast]?
    @State private var replays: [ChannelReplay] = []
    @State private var recordingDraft: IOSRecordingDraft?

    private let directory = SportsDirectory()

    init(event: SportEvent) { _loaded = State(initialValue: event) }

    /// Without its result while that is hidden.
    private var event: SportEvent { scores.shown(loaded) }
    private var hidesScore: Bool { scores.hides(loaded) }

    var body: some View {
        List {
            Section { scoreboard }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            watch
            if !hidesScore, !recap.moments.isEmpty { Section("Key Moments") { ForEach(recap.moments) { momentRow($0) } } }
            periods
            if !hidesScore, !recap.figures.isEmpty { Section("Statistics") { ForEach(recap.figures) { figureRow($0) } } }
            classification
        }
        .navigationTitle(event.competition?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { lockScreenButton }
        .deviceRecordingSheet($recordingDraft)
        .animation(.default, value: hidesScore)
        .task(id: liveTV.isLoadingEPG) { await findChannels() }
        .task { await follow() }
    }

    // MARK: Lock Screen

    /// Asking for it shows the score there, hidden here or not.
    @ToolbarContentBuilder
    private var lockScreenButton: some ToolbarContent {
        if liveScores.followed.contains(loaded.id) {
            ToolbarItem { Button("Remove from Lock Screen", systemImage: "lock.iphone") { Task { await liveScores.unfollow(loaded.id) } }.tint(.accentColor) }
        } else if liveScores.canFollow(loaded) {
            ToolbarItem { Button("Score on Lock Screen", systemImage: "lock.iphone") { Task { await liveScores.follow(loaded) } } }
        }
    }

    // MARK: Score

    private var scoreboard: some View {
        VStack(spacing: 14) {
            if let subtitle = [event.title, event.stage].compactMap({ $0 }).first { Text(subtitle).font(.subheadline).opacity(0.85) }
            if let home = event.home, let away = event.away {
                HStack(alignment: .top) {
                    side(home)
                    VStack(spacing: 6) {
                        if let homeScore = home.score, let awayScore = away.score {
                            Text("\(homeScore) – \(awayScore)").font(.system(size: 44, weight: .bold)).monospacedDigit()
                        }
                        IOSEventStatus(event: event, showsDay: true).font(.headline)
                    }
                    .padding(.top, 12)
                    side(away)
                }
            } else {
                Text(event.name).font(.title.bold()).multilineTextAlignment(.center)
                IOSEventStatus(event: event, showsDay: true).font(.headline)
            }
            if hidesScore {
                Button("Show Score", systemImage: "eye") { scores.reveal(loaded.id) }.buttonStyle(.glass)
            }
        }
        .foregroundStyle(.white)
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(IOSClubGradient(event: event), in: .rect(cornerRadius: 24))
    }

    private func side(_ side: SportEvent.Side) -> some View {
        NavigationLink(value: IOSSportRoute.team(side.team)) {
            VStack(spacing: 8) {
                IOSTeamLogo(team: side.team, size: 72)
                Text(side.team.name).font(.headline).multilineTextAlignment(.center)
            }
        }
        .buttonStyle(.plain)
        .navigationLinkIndicatorVisibility(.hidden)
        .disabled(event.competition?.sport == .tennis)
        .frame(maxWidth: .infinity)
    }

    // MARK: Watch

    @ViewBuilder
    private var watch: some View {
        if event.state != .finished {
            Section("Where to Watch") {
                if broadcasts == nil {
                    Label { Text("Searching…") } icon: { ProgressView() }.foregroundStyle(.secondary)
                } else if broadcasts == [] {
                    Text("No channel in your guide names this event yet.").foregroundStyle(.secondary)
                }
                ForEach(broadcasts ?? []) { broadcast in
                    HStack(spacing: 12) {
                        IOSBroadcastBadge(broadcast: broadcast)
                        VStack(alignment: .leading) {
                            Text(broadcast.channel.name)
                            Text("\(broadcast.program.displayTitle) · \(broadcast.program.timeRange)")
                                .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                        Button("Record", systemImage: "record.circle") {
                            recordingDraft = IOSRecordingDraft(channel: broadcast.channel, program: broadcast.program)
                        }
                        Button("Watch", systemImage: "play.circle.fill") { playback.playLive(broadcast.channel) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .imageScale(.large)
                }
            }
        }
        if !replays.isEmpty {
            Section(event.state == .live ? "Watch from the Start" : "Watch Again") {
                ForEach(replays) { replay in
                    Button { playback.playReplay(replay) { [id = loaded.id] in ScoreGuard.shared.reveal(id) } } label: { Label(replay.channel.name, systemImage: "backward.end.fill") }
                }
            }
        }
    }

    // MARK: Recap

    private func momentRow(_ moment: EventRecap.Moment) -> some View {
        HStack(spacing: 10) {
            if !moment.isHome { Spacer() }
            Text(moment.clock).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            switch moment.kind {
            case .score: Image(systemName: event.competition?.sport.systemImage ?? "circle.fill").accessibilityLabel("Goal")
            case .redCard: RoundedRectangle(cornerRadius: 2).fill(.red).frame(width: 11, height: 15).accessibilityLabel("Red card")
            }
            Text(moment.player ?? "")
            if moment.isHome { Spacer() }
        }
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var periods: some View {
        if let home = event.home, let away = event.away, home.periods.count > 1, event.state != .scheduled {
            Section("By Period") {
                Grid(horizontalSpacing: 16, verticalSpacing: 8) {
                    ForEach([home, away], id: \.team.id) { side in
                        GridRow {
                            Text(side.team.shortName).frame(maxWidth: .infinity, alignment: .leading)
                            ForEach(Array(side.periods.enumerated()), id: \.offset) { Text($1).monospacedDigit().foregroundStyle(.secondary) }
                            if event.competition?.sport != .tennis { Text(side.score ?? "").monospacedDigit().bold() }
                        }
                    }
                }
            }
        }
    }

    private func figureRow(_ figure: EventRecap.Figure) -> some View {
        HStack {
            Text(figure.home).monospacedDigit().frame(width: 80, alignment: .leading)
            Text(figure.kind.title).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            Text(figure.away).monospacedDigit().frame(width: 80, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var classification: some View {
        if event.isRace, !event.sides.isEmpty {
            Section("Classification") {
                ForEach(Array(event.sides.enumerated()), id: \.element.team.id) { index, side in
                    HStack {
                        Text(index + 1, format: .number).monospacedDigit().foregroundStyle(.secondary).frame(width: 30)
                        IOSTeamLogo(team: side.team, size: 22)
                        Text(side.team.name)
                    }
                }
            }
        }
    }

    // MARK: Loading

    /// Loads the recap, and keeps a live event moving.
    private func follow() async {
        guard let competition = event.competition else { return }
        while !Task.isCancelled {
            // Asked for the event as loaded: the hidden one has no sides to match a race's recap with.
            if event.state != .scheduled, let found = try? await directory.recap(of: loaded, in: competition) { recap = found }
            guard event.state == .live || (event.state == .scheduled && event.start < Date().addingTimeInterval(1800)) else { return }
            try? await Task.sleep(for: .seconds(30))
            let day = Calendar.current.dateInterval(of: .day, for: event.start)!
            if let fresh = try? await directory.events(in: competition, during: day).first(where: { $0.id == event.id }) { loaded = fresh }
        }
    }

    private func findChannels() async {
        let shown = await BroadcastGuide.shared.broadcasts(of: [event])[event.id] ?? []
        broadcasts = shown.worthWatching(at: Date())
        let event = event, channels = liveTV.channels
        let logged = BroadcastLog.shared.entry(for: event.id)
        replays = await Task.detached { EventReplays.replays(of: event, broadcasts: shown, logged: logged, channels: channels) }.value
    }
}

extension EventRecap.Figure.Kind {
    var title: LocalizedStringKey {
        switch self {
        case .possession: "Possession"
        case .shots: "Shots"
        case .shotsOnTarget: "Shots on Target"
        case .corners: "Corners"
        case .fouls: "Fouls"
        case .yellowCards: "Yellow Cards"
        case .redCards: "Red Cards"
        case .fieldGoals: "Field Goals"
        case .threePoints: "Three-Pointers"
        case .freeThrows: "Free Throws"
        case .rebounds: "Rebounds"
        case .assists: "Assists"
        case .steals: "Steals"
        case .blocks: "Blocks"
        case .turnovers: "Turnovers"
        case .totalYards: "Total Yards"
        case .passingYards: "Passing Yards"
        case .rushingYards: "Rushing Yards"
        case .firstDowns: "First Downs"
        }
    }
}
