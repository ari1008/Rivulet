// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// A parsed guide and the channels it covers. Programmes stay packed, once per station, and become
/// each channel's own only for the hours asked for.
nonisolated struct StationGuide: Codable, Sendable {
    private let programs: [String: PackedProgrammes]
    private let guideIds: [String: String]

    /// `candidates`: each channel's possible guide ids and names, as `ParseResult.guideIds` takes.
    init(_ result: XMLTVParser.ParseResult, candidates: [String: [String]]) {
        guideIds = result.guideIds(for: candidates).filter { result.programs[$0.value]?.isEmpty == false }
        let used = Set(guideIds.values)
        programs = Dictionary(uniqueKeysWithValues: used.compactMap { id in
            result.programs[id].map { (id, PackedProgrammes($0, channelId: id)) }
        })
    }

    var isEmpty: Bool { guideIds.isEmpty }

    func covers(_ channelId: String) -> Bool { guideIds[channelId] != nil }

    /// What airs between `start` and `end` on `channelIds`; a channel with nothing on is left out.
    func listings(for channelIds: some Sequence<String>, from start: Date, to end: Date) -> [String: [UnifiedProgram]] {
        var listings: [String: [UnifiedProgram]] = [:]
        var stations: [String: [UnifiedProgram]] = [:]
        for channelId in channelIds {
            guard let guideId = guideIds[channelId] else { continue }
            if let station = stations[guideId] {
                if !station.isEmpty { listings[channelId] = station.map { $0.moved(to: channelId) } }
                continue
            }
            let shown = programs[guideId]?.programmes(from: start, to: end)
                .map { $0.toUnifiedProgram(unifiedChannelId: channelId) } ?? []
            stations[guideId] = shown
            if !shown.isEmpty { listings[channelId] = shown }
        }
        return listings
    }
}
