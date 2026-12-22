// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// A notification to show at a time.
nonisolated struct PlannedAlert: Hashable, Identifiable, Sendable {
    let id: String
    let date: Date
    let title: String
    let body: String
}

/// Which matches deserve an alert: those of followed teams, and of followed competitions,
/// that a French or English channel shows.
nonisolated enum SportAlerts {
    /// Before the start, time to sit down.
    static let lead: TimeInterval = 10 * 60
    /// iOS keeps 64 pending notifications for the whole app; the rest go to recordings and releases.
    static let limit = 40

    static func alerts(for events: [SportEvent], broadcasts: [String: [Broadcast]], teamIds: Set<String>,
                       now: Date = Date()) -> [PlannedAlert] {
        let planned = events.compactMap { event -> (isTeam: Bool, alert: PlannedAlert)? in
            let date = event.start.addingTimeInterval(-lead)
            guard event.state == .scheduled, event.hasTime, date > now,
                  let channel = channels(broadcasts[event.id] ?? []) else { return nil }
            let isTeam = teamIds.contains { event.involves($0) }
            let time = event.start.formatted(date: .omitted, time: .shortened)
            return (isTeam, PlannedAlert(id: event.id, date: date, title: event.name,
                                         body: String(localized: "\(event.competition?.name ?? "") at \(time) on \(channel)")))
        }
        // Teams first when there are too many: one was chosen, the other came with its league.
        return planned.sorted { ($0.isTeam ? 0 : 1, $0.alert.date) < ($1.isTeam ? 0 : 1, $1.alert.date) }
            .prefix(limit).map(\.alert)
    }

    /// The first French channel, and the first English one. Nil when neither shows it.
    private static func channels(_ broadcasts: [Broadcast]) -> String? {
        let names = [BroadcastLanguage.french, .english].compactMap { language in
            broadcasts.first { $0.language == language }.map { "\($0.channel.name)" }
        }
        return names.isEmpty ? nil : names.formatted(.list(type: .and))
    }
}
