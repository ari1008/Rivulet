// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI
import WidgetKit

/// The followed teams' current, last or next match. It reads the scores itself, so it needs neither the app nor a server.
struct TeamsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "teams", provider: TeamsProvider()) { TeamsWidgetView(entry: $0) }
            .configurationDisplayName("My Teams")
            .description("Your teams' scores and next matches.")
            .supportedFamilies([.accessoryRectangular, .accessoryInline, .systemSmall, .systemMedium])
    }
}

struct TeamsEntry: TimelineEntry {
    let date: Date
    let events: [SportEvent]
    var followsNobody = false
}

struct TeamsProvider: TimelineProvider {
    /// Each team costs a request or two.
    private static let teamLimit = 6

    func placeholder(in context: Context) -> TeamsEntry { TeamsEntry(date: .now, events: []) }

    func getSnapshot(in context: Context, completion: @escaping (TeamsEntry) -> Void) {
        Task { completion(await Self.entry()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TeamsEntry>) -> Void) {
        Task {
            let entry = await Self.entry()
            // No answer with teams followed: try again soon.
            let next = entry.events.isEmpty && !entry.followsNobody ? Date(timeIntervalSinceNow: 1800) : MatchSpotlight.nextLook(after: entry.events)
            completion(Timeline(entries: [entry], policy: .after(next)))
        }
    }

    private static func entry() async -> TeamsEntry {
        guard let store = TeamWidgetStore() else { return TeamsEntry(date: .now, events: [], followsNobody: true) }
        let state = store.read(), directory = SportsDirectory()
        guard !state.teams.isEmpty else { return TeamsEntry(date: .now, events: [], followsNobody: true) }
        var picks: [SportEvent] = []
        // One after the other: a widget has little memory, and a season's fixtures weigh a lot.
        for team in state.teams.prefix(teamLimit) {
            guard let competition = team.competition,
                  let events = try? await directory.schedule(of: team, in: competition),
                  let pick = MatchSpotlight.pick(from: events) else { continue }
            picks.append(await current(pick, from: directory))
        }
        let shown = Array(MatchSpotlight.ordered(picks).prefix(3)).map(state.shown)
        await store.saveCrests(of: shown.flatMap(\.sides).map(\.team))
        return TeamsEntry(date: .now, events: shown)
    }

    /// A team's schedule lags behind the scoreboard while a match is on.
    private static func current(_ event: SportEvent, from directory: SportsDirectory) async -> SportEvent {
        guard event.state != .finished, event.start < .now, let competition = event.competition else { return event }
        let day = Calendar.current.dateInterval(of: .day, for: event.start)!
        return (try? await directory.events(in: competition, during: day))?.first { $0.id == event.id } ?? event
    }
}

struct TeamsWidgetView: View {
    let entry: TeamsEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content
            .widgetURL(SportLink.url)
            .containerBackground(.fill.tertiary, for: .widget)
    }

    @ViewBuilder private var content: some View {
        if let event = entry.events.first {
            switch family {
            case .accessoryInline: Text(verbatim: inline(event))
            case .accessoryRectangular: lines(event)
            case .systemMedium: VStack(spacing: 10) { ForEach(entry.events) { row($0) } }
            default: small(event)
            }
        } else {
            VStack(spacing: 6) {
                if family != .accessoryInline { Image(systemName: "sportscourt") }
                Text(entry.followsNobody ? "Follow a team in Rivulet" : "No match found").font(.footnote).multilineTextAlignment(.center)
            }
            .foregroundStyle(.secondary)
        }
    }

    private func inline(_ event: SportEvent) -> String {
        guard let home = event.home, let away = event.away else { return event.name }
        return [home.team.shortName, MatchScore(event).line ?? when(event), away.team.shortName].joined(separator: " ")
    }

    private func lines(_ event: SportEvent) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(event.sides, id: \.team.id) { side in
                HStack {
                    Text(verbatim: side.team.shortName).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(verbatim: side.score ?? "").monospacedDigit()
                }
                .font(.headline)
            }
            Text(verbatim: when(event)).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func small(_ event: SportEvent) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: event.competition?.name ?? "").font(.caption2.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
            ForEach(event.sides, id: \.team.id) { side in
                HStack(spacing: 6) {
                    TeamCrest(teamId: side.team.id, size: 26)
                    Text(verbatim: side.team.shortName).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 2)
                    Text(verbatim: side.score ?? "").font(.headline).monospacedDigit()
                }
            }
            Spacer(minLength: 0)
            status(event)
        }
        .accessibilityElement(children: .combine)
    }

    private func row(_ event: SportEvent) -> some View {
        HStack(spacing: 8) {
            if let home = event.home, let away = event.away {
                Text(verbatim: home.team.shortName).lineLimit(1).frame(maxWidth: .infinity, alignment: .trailing)
                TeamCrest(teamId: home.team.id, size: 22)
                VStack(spacing: 0) {
                    if let line = MatchScore(event).line { Text(verbatim: line).font(.headline).monospacedDigit() }
                    status(event)
                }
                .frame(width: 88)
                TeamCrest(teamId: away.team.id, size: 22)
                Text(verbatim: away.team.shortName).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.footnote.weight(.medium))
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }

    private func status(_ event: SportEvent) -> some View {
        Text(verbatim: when(event)).font(.caption2).foregroundStyle(event.state == .live ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary)).lineLimit(1)
    }

    private func when(_ event: SportEvent) -> String {
        switch event.state {
        case .live: return event.clock ?? String(localized: "LIVE")
        case .finished, .postponed: return String(localized: "Finished")
        case .scheduled:
            let isToday = Calendar.current.isDateInToday(event.start)
            let day = event.start.formatted(.dateTime.weekday(.abbreviated).day())
            guard event.hasTime else { return day }
            let time = event.start.formatted(date: .omitted, time: .shortened)
            return isToday ? time : "\(day) \(time)"
        }
    }
}
