// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

extension SportEvent {
    /// Who plays, when and where, and nothing of how it went. The clock goes too: extra time tells of a draw.
    nonisolated var withoutResult: SportEvent {
        let sides = isRace ? [] : sides.map { Side(team: $0.team) }
        return SportEvent(id: id, competitionId: competitionId, title: title, stage: stage, start: start, hasTime: hasTime,
                          state: state, clock: nil, sides: sides, isRace: isRace, networks: networks)
    }
}
