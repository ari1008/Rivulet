// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// A team's page: its next match and channel, the coming matches and the results.
struct IOSSportTeamView: View {
    let team: SportTeam
    @ObservedObject private var follows = SportFollowStore.shared
    @ObservedObject private var liveTV = LiveTVDataStore.shared
    @State private var events: [SportEvent]?
    @State private var broadcasts: [String: [Broadcast]] = [:]
    @State private var ranking: (table: StandingsTable, row: StandingsTable.Row)?

    private var coming: [SportEvent] { (events ?? []).filter { $0.state == .scheduled || $0.state == .live } }
    private var results: [SportEvent] { (events ?? []).filter { $0.state == .finished }.reversed() }

    var body: some View {
        List {
            Section { header }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            if let next = coming.first {
                Section("Next Match") { IOSSportEventRow(event: next, broadcasts: broadcasts[next.id] ?? [], showsDay: true) }
            }
            if coming.count > 1 { Section("Coming Up") { rows(coming.dropFirst().prefix(10)) } }
            if !results.isEmpty { Section("Results") { rows(results.prefix(15)) } }
            if events == nil { HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear) }
            if events?.isEmpty == true { Text("No matches found for this team.").foregroundStyle(.secondary) }
        }
        .navigationTitle(team.shortName)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func rows(_ events: some RandomAccessCollection<SportEvent>) -> some View {
        ForEach(Array(events)) { IOSSportEventRow(event: $0, broadcasts: broadcasts[$0.id] ?? [], showsDay: true) }
    }

    private var header: some View {
        HStack(spacing: 18) {
            IOSTeamLogo(team: team, size: 84)
            VStack(alignment: .leading, spacing: 6) {
                Text(team.name).font(.title.bold())
                if let ranking {
                    Text("No. \(ranking.row.rank) in \(ranking.table.name)").font(.subheadline)
                }
                let isFollowed = follows.follows(team)
                Button { follows.toggle(team) } label: {
                    Label(isFollowed ? "Following" : "Follow", systemImage: isFollowed ? "star.fill" : "star")
                }
                .buttonStyle(.glass)
                .sensoryFeedback(.selection, trigger: isFollowed)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(20)
        .background((team.tint ?? Color(white: 0.2)).gradient, in: .rect(cornerRadius: 24))
    }

    private func load() async {
        guard let competition = team.competition else { return events = [] }
        let directory = SportsDirectory()
        let found = (try? await directory.schedule(of: team, in: competition)) ?? events ?? []
        events = found
        let channels = liveTV.channels, guide = liveTV.epg
        broadcasts = await Task.detached {
            let span = DateInterval(start: Date().addingTimeInterval(-4 * 3600), duration: 8 * 86_400)
            return BroadcastFinder(channels: channels, guide: guide, during: span)
                .broadcasts(of: found.filter { span.contains($0.start) })
        }.value
        let tables = (try? await directory.standings(in: competition)) ?? []
        ranking = tables.lazy.compactMap { table in table.rows.first { $0.team == team }.map { (table, $0) } }.first
    }
}
