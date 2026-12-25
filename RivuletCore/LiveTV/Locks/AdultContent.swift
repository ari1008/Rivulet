// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Finds the pornography of an IPTV source: by the mark panels put on a channel or a film (`is_adult`), and by the
/// folder's name, as many panels mark nothing ("ADULTS" and "XXX" are the usual ones). An age rating or "18+" is not
/// enough: a violent film has them too. It can be wrong, so the viewer has the last word (`AdultLock`).
nonisolated enum AdultContent {
    struct Found: Codable, Equatable, Sendable {
        /// Folders of it.
        var folders: Set<ChannelFolder> = []
        /// Folders with a few such titles among others.
        var mixed: Set<ChannelFolder> = []
    }

    private static let words: Set<String> = [
        "adult", "adults", "adulte", "adultes", "adulto", "adultos", "adulti", "erwachsene", "yetiskin",
        "xxx", "hentai", "brazzers", "dorcel", "playboy", "penthouse",
    ]
    private static let beginnings = ["porn", "erotic", "erotik", "erotiq"]
    /// "Young Adult", "Sans adultes".
    private static let excusedBefore: Set<String> = ["young", "jeune", "jeunes", "no", "non", "not", "sans", "hors", "without"]
    /// "Adult Swim", a cartoon channel, and "Adult Animation".
    private static let excusedAfter: Set<String> = ["swim", "animation"]

    static func isNamed(_ name: String) -> Bool {
        let text = name.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        let parts = text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        for (index, part) in parts.enumerated() {
            if beginnings.contains(where: part.hasPrefix) { return true }
            guard words.contains(part) else { continue }
            if index > 0, excusedBefore.contains(parts[index - 1]) { continue }
            if index + 1 < parts.count, excusedAfter.contains(parts[index + 1]) { continue }
            return true
        }
        // "Films X", but not "Films X-Men".
        guard let last = parts.indices.last, last > 0, parts[last] == "x" else { return false }
        return ["film", "films", "movies", "vod"].contains(parts[last - 1])
    }

    /// `items` gives each title's folders and whether it is marked. A folder is adult by its name, or when half of it
    /// is marked.
    static func found(in items: some Sequence<(folders: [ChannelFolder], isAdult: Bool)>) -> Found {
        var counts: [ChannelFolder: (all: Int, adult: Int)] = [:]
        for item in items {
            for folder in item.folders {
                counts[folder, default: (0, 0)].all += 1
                if item.isAdult { counts[folder, default: (0, 0)].adult += 1 }
            }
        }
        return found(counts: counts)
    }

    /// The same, from how many titles each folder holds and how many of them are marked.
    static func found(counts: [ChannelFolder: (all: Int, adult: Int)]) -> Found {
        var found = Found()
        for (folder, count) in counts {
            if count.adult * 2 >= count.all || isNamed(folder.title) {
                found.folders.insert(folder)
            } else if count.adult > 0 {
                found.mixed.insert(folder)
            }
        }
        return found
    }
}

nonisolated extension UnifiedChannel {
    var folder: ChannelFolder? { LiveGroupOrder.trimmed(groupTitle).map { ChannelFolder(sourceId: sourceId, title: $0) } }
}
