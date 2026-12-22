// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// A competition's page: matches around today, the table and the teams.
struct IOSSportCompetitionView: View {
    private enum Page: Hashable { case matches, table, teams }

    let competition: Competition
    @ObservedObject private var follows = SportFollowStore.shared
    @ObservedObject private var scores = ScoreGuard.shared
    /// The table tells who won last, so it waits for a tap while scores are hidden.
    @State private var showsTable = false
    @State private var page = Page.matches
    @State private var events: [SportEvent]?
    @State private var broadcasts: [String: [Broadcast]] = [:]
    @State private var tables: [StandingsTable] = []
    @State private var teams: [SportTeam] = []

    var body: some View {
        List {
            Picker("Page", selection: $page) {
                Text("Matches").tag(Page.matches)
                if !tables.isEmpty { Text("Table").tag(Page.table) }
                if !teams.isEmpty { Text("Teams").tag(Page.teams) }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            switch page {
            case .matches: matches
            case .table where scores.isOn && !showsTable:
                ContentUnavailableView {
                    Label("Table Hidden", systemImage: "eye.slash")
                } description: {
                    Text("It would give away the latest results.")
                } actions: {
                    Button("Show Table") { showsTable = true }.buttonStyle(.glass)
                }
                .listRowBackground(Color.clear)
            case .table: ForEach(tables) { table in Section(table.name) { ForEach(table.rows) { tableRow($0) } } }
            case .teams: ForEach(teams) { IOSSportTeamRow(team: $0) }
            }
        }
        .navigationTitle(competition.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                IOSFollowButton(isFollowed: follows.follows(competition)) { follows.toggle(competition) }
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    @ViewBuilder
    private var matches: some View {
        let coming = (events ?? []).filter { $0.state != .finished }, results = (events ?? []).filter { $0.state == .finished }
        if !coming.isEmpty { Section("Coming Up") { rows(coming.prefix(40)) } }
        if !results.isEmpty { Section("Results") { rows(results.reversed().prefix(40)) } }
        if events == nil {
            HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear)
        } else if events?.isEmpty == true {
            Text("No matches in these weeks.").foregroundStyle(.secondary)
        }
    }

    private func rows(_ events: some RandomAccessCollection<SportEvent>) -> some View {
        ForEach(Array(events)) { IOSSportEventRow(event: $0, broadcasts: broadcasts[$0.id] ?? [], showsDay: true) }
    }

    private func tableRow(_ row: StandingsTable.Row) -> some View {
        NavigationLink(value: IOSSportRoute.team(row.team)) {
            HStack(spacing: 10) {
                Text(row.rank, format: .number).monospacedDigit().foregroundStyle(.secondary).frame(width: 28)
                IOSTeamLogo(team: row.team, size: 22)
                Text(row.team.shortName).lineLimit(1)
                Spacer(minLength: 4)
                if let record = row.record { Text(record).foregroundStyle(.secondary) }
                if let difference = row.difference { Text(difference).foregroundStyle(.secondary).frame(width: 52, alignment: .trailing) }
                Text(row.points ?? "").bold().frame(width: 52, alignment: .trailing)
            }
            .monospacedDigit()
        }
        .disabled(competition.sport == .motorsport)
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        let directory = SportsDirectory()
        let isDaily = competition.sport == .basketball || competition.sport == .americanFootball || competition.sport == .tennis
        let day: TimeInterval = 86_400
        // Boards read day by day would cost one request for each.
        let span = isDaily ? DateInterval(start: Date(timeIntervalSinceNow: -4 * day), duration: 11 * day)
            : DateInterval(start: Date(timeIntervalSinceNow: -30 * day), duration: 75 * day)
        async let loadedTables = try? directory.standings(in: competition)
        async let loadedTeams = try? directory.teams(in: competition)
        var found = (try? await directory.events(in: competition, during: span)) ?? events ?? []
        if competition.source == .guideOnly { found += await BroadcastGuide.shared.airings(of: competition, from: Date(), days: 8) }
        events = found
        tables = await loadedTables ?? []
        teams = await loadedTeams ?? []
        broadcasts = await BroadcastGuide.shared.broadcasts(of: found)
    }
}

struct IOSSportTeamRow: View {
    let team: SportTeam
    @ObservedObject private var follows = SportFollowStore.shared

    var body: some View {
        HStack {
            NavigationLink(value: IOSSportRoute.team(team)) {
                HStack(spacing: 12) {
                    IOSTeamLogo(team: team, size: 28)
                    Text(team.name)
                }
            }
            IOSFollowButton(isFollowed: follows.follows(team)) { follows.toggle(team) }
        }
    }
}

/// What the viewer follows, then every competition by sport.
struct IOSSportBrowseView: View {
    @ObservedObject private var follows = SportFollowStore.shared
    @ObservedObject private var scores = ScoreGuard.shared

    var body: some View {
        List {
            if follows.teams.isEmpty {
                Section { Text("Open a competition and tap the star next to a team to follow it.").foregroundStyle(.secondary) }
            } else {
                Section("My Teams") { ForEach(follows.teams) { IOSSportTeamRow(team: $0) } }
            }
            Section {
                NavigationLink { IOSAlertSettingsView() } label: { Label("Alerts", systemImage: "bell") }
                Toggle(isOn: $scores.isOn) { Label("Hide Scores", systemImage: "eye.slash") }
            } footer: {
                Text("A score shows once you have watched the replay to its end, or when you ask for it.")
            }
            ForEach(Sport.allCases) { sport in
                Section(sport.title) {
                    ForEach(Competition.all.filter { $0.sport == sport }) { competition in
                        HStack {
                            NavigationLink(value: IOSSportRoute.competition(competition)) { Text(competition.name) }
                            IOSFollowButton(isFollowed: follows.follows(competition)) { follows.toggle(competition) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Teams and Competitions")
        .navigationBarTitleDisplayMode(.inline)
    }
}
