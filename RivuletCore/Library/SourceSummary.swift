// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Where a title plays from, in a few words: "Plex, 4K", and what else has it: "Emby", or how many files there are.
nonisolated struct SourceSummary: Equatable {
    let current: String
    /// The other servers that have it, best first.
    let otherServers: [String]
    /// Every file, on every server.
    let fileCount: Int

    /// Nil with a single file: there is nothing to pick. `options` are best first, as `VersionPicker` lists them.
    init?(server: String?, options: [VersionPicker.Option], copies: [VersionPicker.Copy]) {
        guard options.count > 1 else { return nil }
        // Play starts the best file of the copy on screen.
        let best = options.first { $0.copy == nil } ?? options[0]
        current = [server, best.source.resolutionBadge].compactMap(\.self).joined(separator: ", ")
        var seen: Set<String> = Set([server].compactMap(\.self))
        otherServers = options.compactMap { option in
            option.copy.flatMap { shown in copies.first { $0.item.ref == shown.ref }?.server }
        }.filter { seen.insert($0).inserted }
        fileCount = options.count
    }

    /// What stands at the end of the line.
    var alternatives: String {
        otherServers.isEmpty ? String(localized: "\(fileCount) versions")
            : String(localized: "Also on \(otherServers.formatted(.list(type: .and)))")
    }
}
