// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

nonisolated extension UnifiedProgram {
    func isAiring(at date: Date) -> Bool { startTime <= date && endTime > date }

    /// How much of it has aired, from 0 to 1; nil when it is not on.
    func progress(at date: Date) -> Double? {
        guard isAiring(at: date) else { return nil }
        return date.timeIntervalSince(startTime) / endTime.timeIntervalSince(startTime)
    }

    /// Something to watch, not a line that fills a hole in the guide.
    var isRealProgramme: Bool { !id.contains(":placeholder:") && !isEmptySlot && !isPregameBlock }

    /// "until 20:45"
    var untilText: String { String(localized: "Until \(endTime.formatted(date: .omitted, time: .shortened))") }
}
