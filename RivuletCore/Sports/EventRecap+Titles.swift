// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

extension EventRecap.Figure.Kind {
    var title: String {
        switch self {
        case .possession: String(localized: "Possession")
        case .shots: String(localized: "Shots")
        case .shotsOnTarget: String(localized: "Shots on Target")
        case .corners: String(localized: "Corners")
        case .fouls: String(localized: "Fouls")
        case .yellowCards: String(localized: "Yellow Cards")
        case .redCards: String(localized: "Red Cards")
        case .fieldGoals: String(localized: "Field Goals")
        case .threePoints: String(localized: "Three-Pointers")
        case .freeThrows: String(localized: "Free Throws")
        case .rebounds: String(localized: "Rebounds")
        case .assists: String(localized: "Assists")
        case .steals: String(localized: "Steals")
        case .blocks: String(localized: "Blocks")
        case .turnovers: String(localized: "Turnovers")
        case .totalYards: String(localized: "Total Yards")
        case .passingYards: String(localized: "Passing Yards")
        case .rushingYards: String(localized: "Rushing Yards")
        case .firstDowns: String(localized: "First Downs")
        }
    }
}
