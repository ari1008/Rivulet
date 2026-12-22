// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

extension SportEvent {
    /// The channel a tap on the event plays: only while the event is on, and nil when no channel shows it.
    /// `broadcasts` come best first. One already showing the event goes before one that joins it later.
    nonisolated func liveChannel(among broadcasts: [Broadcast], at now: Date) -> UnifiedChannel? {
        guard state == .live else { return nil }
        let onAir = broadcasts.first { $0.program.startTime <= now && $0.program.endTime > now }
        return (onAir ?? broadcasts.worthWatching(at: now).first)?.channel
    }
}
