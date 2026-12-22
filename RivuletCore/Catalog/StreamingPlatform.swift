// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

/// A streaming service whose own titles make a collection. Servers do not say where a title
/// streams, only who made it, so this is the service's productions, not its current catalogue.
nonisolated enum StreamingPlatform: String, CaseIterable, Sendable {
    case netflix, disney, primeVideo, appleTV, hboMax, hulu, paramountPlus, peacock, canalPlus, crunchyroll

    /// Brand names, the same in every language.
    var name: String {
        switch self {
        case .netflix: "Netflix"
        case .disney: "Disney"
        case .primeVideo: "Prime Video"
        case .appleTV: "Apple TV"
        case .hboMax: "HBO Max"
        case .hulu: "Hulu"
        case .paramountPlus: "Paramount+"
        case .peacock: "Peacock"
        case .canalPlus: "Canal+"
        case .crunchyroll: "Crunchyroll"
        }
    }

    /// Studio and network names, lowercased: a studio belongs when it is one or starts with one as whole words.
    private var studios: [String] {
        switch self {
        case .netflix: ["netflix"]
        case .disney: ["disney", "disney+", "walt disney", "pixar", "marvel studios", "lucasfilm", "disneynature"]
        case .primeVideo: ["amazon", "prime video"]
        case .appleTV: ["apple tv", "apple tv+", "apple original films", "apple studios"]
        case .hboMax: ["hbo", "max originals"]
        case .hulu: ["hulu"]
        case .paramountPlus: ["paramount+"]
        case .peacock: ["peacock"]
        case .canalPlus: ["canal+"]
        case .crunchyroll: ["crunchyroll"]
        }
    }

    /// Canal+ funds most French films, so only its shows are its own.
    private var countsMovies: Bool { self != .canalPlus }

    func made(_ entry: CatalogEntry) -> Bool {
        guard countsMovies || entry.item.kind == .show else { return false }
        return entry.studios.contains { studio in
            let name = studio.lowercased()
            return studios.contains { name == $0 || name.hasPrefix($0 + " ") }
        }
    }
}
