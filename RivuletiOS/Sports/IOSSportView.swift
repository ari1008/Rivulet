// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// The Sport page: a day of matches, the followed teams on top, then one block per competition.
struct IOSSportView: View {
    @StateObject private var hub = SportsHub()
    @ObservedObject private var follows = SportFollowStore.shared
    @ObservedObject private var liveTV = LiveTVDataStore.shared
    @ObservedObject private var scores = ScoreGuard.shared
    @State private var sport: Sport?
    @State private var day = Calendar.current.startOfDay(for: Date())
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            Section {
                IOSDayStrip(day: $day)
                sportPicker
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            highlights
            ForEach(hub.sections(sport: sport, follows: follows)) { section in
                Section {
                    ForEach(section.events) { IOSSportEventRow(event: $0, broadcasts: hub.broadcasts[$0.id] ?? []) }
                } header: {
                    competitionHeader(section.competition)
                }
            }
            footer
        }
        .navigationTitle("Sport")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Toggle(isOn: $scores.isOn) { Label("Hide Scores", systemImage: scores.isOn ? "eye.slash" : "eye") }
                    .sensoryFeedback(.selection, trigger: scores.isOn)
            }
            ToolbarItem(placement: .primaryAction) {
                NavigationLink(value: IOSSportRoute.browse) { Label("Teams and Competitions", systemImage: "star.circle") }
            }
        }
        .refreshable { await hub.show(day) }
        .task(id: day) { await hub.show(day) }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                if !Task.isCancelled { await hub.refreshLive() }
            }
        }
        .task(id: liveTV.isLoadingEPG) { if !liveTV.isLoadingEPG { await hub.findBroadcasts() } }
    }

    private var sportPicker: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                chip(String(localized: "All"), systemImage: "sportscourt", value: nil)
                ForEach(Sport.allCases) { chip($0.title, systemImage: $0.systemImage, value: $0) }
            }
            .padding(.horizontal, 4)
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ title: String, systemImage: String, value: Sport?) -> some View {
        let isOn = sport == value
        return Button { sport = value } label: {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    @ViewBuilder
    private var highlights: some View {
        let events = hub.highlights(follows).filter { sport == nil || $0.competition?.sport == sport }
        if !events.isEmpty {
            Section("For You") {
                ScrollView(.horizontal) {
                    HStack(spacing: 14) {
                        ForEach(events) { IOSSportEventCard(event: $0, broadcasts: hub.broadcasts[$0.id] ?? []) }
                    }
                }
                .scrollIndicators(.hidden)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
    }

    private func competitionHeader(_ competition: Competition) -> some View {
        HStack {
            NavigationLink(value: IOSSportRoute.competition(competition)) {
                HStack(spacing: 6) {
                    Image(systemName: competition.sport.systemImage)
                    Text(competition.name)
                    Image(systemName: "chevron.forward").font(.caption2)
                }
            }
            .buttonStyle(.plain)
            .navigationLinkIndicatorVisibility(.hidden)
            Spacer()
            IOSFollowButton(isFollowed: follows.follows(competition)) { follows.toggle(competition) }
        }
        .textCase(nil)
    }

    @ViewBuilder
    private var footer: some View {
        if hub.isLoading {
            HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear)
        } else if hub.sections(sport: sport, follows: follows).isEmpty {
            ContentUnavailableView("Nothing on This Day", systemImage: "sportscourt", description: Text("Pick another day or another sport."))
                .listRowBackground(Color.clear)
        }
        let missing = Competition.all.filter { hub.failed.contains($0.id) && (sport == nil || $0.sport == sport) }.map(\.name)
        if !missing.isEmpty {
            Text("No answer for \(missing.formatted()). Pull down to try again.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .listRowBackground(Color.clear)
        }
    }
}

/// Three days back, ten ahead.
private struct IOSDayStrip: View {
    @Binding var day: Date

    var body: some View {
        let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
        let days = (-3...10).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(days, id: \.self) { date in
                        let isOn = date == day
                        Button { day = date } label: {
                            VStack(spacing: 2) {
                                Text(date == today ? String(localized: "Today") : date.formatted(.dateTime.weekday(.abbreviated)))
                                    .font(.caption.weight(.medium))
                                Text(date, format: .dateTime.day()).font(.headline)
                            }
                            .frame(width: 74, height: 50)
                            .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                            .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                        .id(date)
                    }
                }
                .padding(.horizontal, 4)
            }
            .scrollIndicators(.hidden)
            .onAppear { proxy.scrollTo(day, anchor: .center) }
        }
    }
}

/// A match in its two clubs' colors.
struct IOSSportEventCard: View {
    private let loaded: SportEvent
    private let broadcasts: [Broadcast]
    @ObservedObject private var scores = ScoreGuard.shared

    init(event: SportEvent, broadcasts: [Broadcast]) { (loaded, self.broadcasts) = (event, broadcasts) }

    private var event: SportEvent { scores.shown(loaded) }

    var body: some View {
        let channel = loaded.liveChannel(among: broadcasts, at: Date())
        IOSSportEventLink(event: loaded, channel: channel) { card(showing: channel ?? broadcasts.first?.channel) }
            .navigationLinkIndicatorVisibility(.hidden)
            .accessibilityElement(children: .combine)
            .overlay(alignment: .topTrailing) {
                if channel != nil { IOSSportEventInfoButton(event: loaded).tint(.white) }
            }
            .buttonStyle(.plain)
            .scoreMenu(loaded)
    }

    private func card(showing channel: UnifiedChannel?) -> some View {
        VStack(spacing: 12) {
            Text(event.competition?.name ?? "").font(.caption.weight(.semibold)).opacity(0.85)
            if let home = event.home, let away = event.away {
                HStack {
                    side(home)
                    VStack(spacing: 4) {
                        if let homeScore = home.score, let awayScore = away.score {
                            Text("\(homeScore) – \(awayScore)").font(.title2.bold()).monospacedDigit().fixedSize()
                        } else if scores.hides(loaded) {
                            IOSHiddenScore().font(.title3)
                        }
                        IOSEventStatus(event: event).font(.footnote.weight(.semibold))
                    }
                    side(away)
                }
            } else {
                Text(event.name).font(.headline).multilineTextAlignment(.center)
                IOSEventStatus(event: event).font(.footnote.weight(.semibold))
            }
            Label(channel?.name ?? String(localized: "No channel found"), systemImage: channel == nil ? "tv.slash" : "play.tv.fill")
                .font(.caption)
                .lineLimit(1)
                .opacity(channel == nil ? 0.7 : 1)
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(width: 300, height: 170)
        .background(IOSClubGradient(event: event), in: .rect(cornerRadius: 20))
    }

    private func side(_ side: SportEvent.Side) -> some View {
        VStack(spacing: 6) {
            IOSTeamLogo(team: side.team, size: 48)
            Text(side.team.shortName).font(.caption.weight(.medium)).lineLimit(2).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }
}

struct IOSClubGradient: ShapeStyle {
    let event: SportEvent

    func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
        LinearGradient(colors: [event.home?.team.tint ?? Color(white: 0.2), Color(white: 0.1), event.away?.team.tint ?? Color(white: 0.2)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
