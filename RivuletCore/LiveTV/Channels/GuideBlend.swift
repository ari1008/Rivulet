// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Makes one channel's listings out of two guides: the first is kept, the second fills its holes.
nonisolated enum GuideBlend {
    /// Shorter gaps are the slack between two programmes.
    private static let shortestHole: TimeInterval = 10 * 60
    /// Two guides round the same programme differently.
    private static let sameTime: TimeInterval = 10 * 60
    /// How much of a window may be empty before another guide is worth reading.
    private static let toleratedEmptiness: TimeInterval = 30 * 60

    /// `first` with what `second` knows and it does not. Both are sorted by start.
    static func blending(_ first: [UnifiedProgram], with second: [UnifiedProgram], on channel: UnifiedChannel) -> [UnifiedProgram] {
        guard !second.isEmpty else { return first }
        let isStandIn = standInTest(for: channel)
        let kept = first.filter { !isStandIn($0) }
        guard !kept.isEmpty else { return second }
        return (described(kept, by: second) + fillers(from: second, around: kept)).sorted { $0.startTime < $1.startTime }
    }

    /// Whether a channel's listings leave something to fill between `start` and `end`.
    static func isThin(_ programs: [UnifiedProgram], on channel: UnifiedChannel, from start: Date, to end: Date) -> Bool {
        let isStandIn = standInTest(for: channel)
        let shown = programs.filter { $0.endTime > start && $0.startTime < end && !isStandIn($0) }
        var covered = start, empty: TimeInterval = 0
        for program in shown {
            empty += max(0, program.startTime.timeIntervalSince(covered))
            covered = max(covered, program.endTime)
        }
        empty += max(0, end.timeIntervalSince(covered))
        return empty > toleratedEmptiness || shown.filter { !$0.isDescribed }.count * 2 > shown.count
    }

    // MARK: Holes

    /// The parts of `programs` no programme of `kept` covers.
    private static func fillers(from programs: [UnifiedProgram], around kept: [UnifiedProgram]) -> [UnifiedProgram] {
        var fillers: [UnifiedProgram] = []
        var next = 0
        for program in programs {
            while next < kept.count, kept[next].endTime <= program.startTime { next += 1 }
            var free = program.startTime
            var index = next
            while index < kept.count, kept[index].startTime < program.endTime {
                append(program, from: free, to: kept[index].startTime, to: &fillers)
                free = max(free, kept[index].endTime)
                index += 1
            }
            append(program, from: free, to: program.endTime, to: &fillers)
        }
        return fillers
    }

    private static func append(_ program: UnifiedProgram, from start: Date, to end: Date, to fillers: inout [UnifiedProgram]) {
        if start == program.startTime, end == program.endTime {
            fillers.append(program)
        } else if end.timeIntervalSince(start) >= shortestHole {
            fillers.append(program.clipped(from: start, to: end))
        }
    }

    // MARK: Descriptions

    /// Programmes that come with a bare title take the other guide's entry for the same hours.
    /// One a server can record keeps its own: recording goes by its id.
    private static func described(_ kept: [UnifiedProgram], by programs: [UnifiedProgram]) -> [UnifiedProgram] {
        var next = 0
        return kept.map { program in
            while next < programs.count, programs[next].startTime < program.startTime.addingTimeInterval(-sameTime) { next += 1 }
            guard !program.isDescribed, program.sourceGuid == nil else { return program }
            let candidates = programs[next...].prefix { $0.startTime <= program.startTime.addingTimeInterval(sameTime) }
            let match = candidates.first { $0.isDescribed && abs($0.endTime.timeIntervalSince(program.endTime)) <= sameTime }
            // Its hours stay: they fit the programmes around it.
            return match?.clipped(from: program.startTime, to: program.endTime) ?? program
        }
    }

    // MARK: Stand-ins

    /// Tells the blocks a panel fills an unknown channel with: "No information", or the channel's own name all day.
    private static func standInTest(for channel: UnifiedChannel) -> (UnifiedProgram) -> Bool {
        let name = TeamNames.folded(ChannelName.title(of: channel.providerName))
        return { program in
            let title = TeamNames.folded(program.title)
            return title.isEmpty || title == name || standIns.contains(title)
        }
    }

    private static let standIns: Set<String> = [
        "no information", "no information available", "no info", "no data", "no epg", "no epg available", "epg not available",
        "no programme information", "no program information", "no programme", "no program", "to be announced", "tba", "n a", "unknown",
        "pas d information", "pas d informations", "aucune information", "aucune information disponible", "aucun programme",
        "programme non disponible", "programme inconnu", "information non disponible",
        "sin informacion", "sin programacion", "programacion no disponible",
        "sem informacao", "sem programacao", "programacao nao disponivel",
    ]
}

private extension UnifiedProgram {
    nonisolated var isDescribed: Bool { description?.isEmpty == false }
}
