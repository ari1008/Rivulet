// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import ActivityKit
import Foundation

/// A match on the Lock Screen. Compiled into the app, which updates it, and the widget extension, which draws it.
nonisolated struct MatchActivityAttributes: ActivityAttributes {
    typealias ContentState = MatchScore

    struct Side: Codable, Hashable, Sendable {
        let teamId: String
        let name: String
    }

    let eventId: String
    let competitionId: String
    let competitionName: String
    let start: Date
    let home: Side
    let away: Side

    /// Nil for a race: there are no two sides to show.
    init?(_ event: SportEvent) {
        guard let home = event.home, let away = event.away else { return nil }
        eventId = event.id
        competitionId = event.competitionId
        competitionName = event.competition?.name ?? ""
        start = event.start
        self.home = Side(teamId: home.team.id, name: home.team.shortName)
        self.away = Side(teamId: away.team.id, name: away.team.shortName)
    }
}
