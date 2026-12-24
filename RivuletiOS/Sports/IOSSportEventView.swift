// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// One match or race: score, where to watch it live or again, what happened.
struct IOSSportEventView: View {
    @StateObject private var page: SportEventPage
    @ObservedObject private var scores = ScoreGuard.shared
    @ObservedObject private var liveScores = IOSLiveScores.shared
    @ObservedObject private var liveTV = LiveTVDataStore.shared
    @EnvironmentObject private var playback: IOSPlaybackController
    @State private var recordingDraft: IOSRecordingDraft?

    init(event: SportEvent) { _page = StateObject(wrappedValue: SportEventPage(event: event)) }

    private var loaded: SportEvent { page.event }
    private var recap: EventRecap { page.recap }
    private var broadcasts: [Broadcast]? { page.broadcasts }
    private var replays: [ChannelReplay] { page.replays }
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
        .task(id: liveTV.isLoadingEPG) { await page.findChannels() }
        .task { await page.follow() }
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
                                .lineLimit(1).minimumScaleFactor(0.5)
                        }
                        IOSEventStatus(event: event, showsDay: true).font(.headline)
                    }
                    .padding(.top, 12)
                    // The score takes its room first; the names wrap in what is left.
                    .layoutPriority(1)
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
        .padding(.vertical, 24)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .background(IOSClubGradient(event: event), in: .rect(cornerRadius: 24))
    }

    private func side(_ side: SportEvent.Side) -> some View {
        NavigationLink(value: IOSSportRoute.team(side.team)) {
            VStack(spacing: 8) {
                IOSTeamLogo(team: side.team, size: 72)
                Text(side.team.name).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
            }
        }
        .buttonStyle(.plain)
        .navigationLinkIndicatorVisibility(.hidden)
        .disabled(event.competition?.sport == .tennis)
        // Room for the longest words, like "Timberwolves".
        .frame(minWidth: 100, maxWidth: .infinity)
    }

    // MARK: Watch

    @ViewBuilder
    private var watch: some View {
        if event.state != .finished {
            Section("Where to Watch") {
                if broadcasts == nil {
                    Label { Text("Searching…") } icon: { ProgressView() }.foregroundStyle(.secondary)
                } else if broadcasts == [] {
                    Text(event.noChannelText).foregroundStyle(.secondary)
                }
                ForEach(broadcasts ?? []) { broadcast in
                    HStack(spacing: 12) {
                        IOSBroadcastBadge(broadcast: broadcast)
                        VStack(alignment: .leading) {
                            Text(broadcast.channel.name)
                            detail(of: broadcast)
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

    private func detail(of broadcast: Broadcast) -> Text {
        switch broadcast.origin {
        case .guide, .channelName: Text("\(broadcast.program.displayTitle) · \(broadcast.program.timeRange)")
        // The hours are the match's: this channel's guide does not list it.
        case .announced: Text("Announced on this channel · \(broadcast.program.startTime.formatted(date: .omitted, time: .shortened))")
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
                            Text(side.team.shortName).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, alignment: .leading)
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
}
