// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

extension LiveTVDataStore {
    /// What a station shows at `date`. Its copies do not all have a guide.
    func program(on station: Station, at date: Date) -> UnifiedProgram? {
        station.copies.lazy.compactMap { self.program(for: $0, at: date) }.first
    }

    /// What follows on a station, without the lines that fill holes in the guide.
    func programs(on station: Station, after date: Date, limit: Int) -> [UnifiedProgram] {
        let guide = station.copies.lazy.compactMap { self.epg[$0.id] }.first { !$0.isEmpty } ?? []
        return Array(guide.lazy.filter { $0.startTime > date && $0.isRealProgramme }.prefix(limit))
    }
}
