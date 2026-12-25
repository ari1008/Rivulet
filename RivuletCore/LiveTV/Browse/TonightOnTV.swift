// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The main programme of the evening on each channel.
nonisolated enum TonightOnTV {
    /// The longest one that starts in prime time and has yet to begin, channel by channel. Nothing late at night.
    static func programmes(on channels: [UnifiedChannel], epg: [String: [UnifiedProgram]], now: Date,
                           calendar: Calendar = .current) -> [(channel: UnifiedChannel, program: UnifiedProgram)] {
        let prime = primeTime(of: now, calendar: calendar)
        return channels.compactMap { channel in
            let evening = (epg[channel.id] ?? []).filter { $0.startTime > now && prime.contains($0.startTime) && $0.isRealProgramme }
            // The earlier of two as long.
            return evening.max { ($0.duration, $1.startTime) < ($1.duration, $0.startTime) }.map { (channel, $0) }
        }
    }

    private static func primeTime(of now: Date, calendar: Calendar) -> DateInterval {
        // The evening starts at five: this is a quarter past eight to a quarter to eleven.
        DateInterval(start: TonightPlan.evening(of: now, calendar: calendar).start.addingTimeInterval(3.25 * 3600), duration: 2.5 * 3600)
    }
}

private nonisolated extension UnifiedProgram {
    var duration: TimeInterval { endTime.timeIntervalSince(startTime) }
}
