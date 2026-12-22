// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

/// A streaming service whose titles make a collection: those it streams (`StreamingGuide`), or, for
/// a title the guide does not know, those it made. Servers only name the studio.
nonisolated enum StreamingPlatform: String, CaseIterable, Codable, Sendable {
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

    /// JustWatch's names, lowercased, which add the plan or the reseller ("Netflix Standard with Ads",
    /// "HBO Max Amazon Channel").
    private var providers: [String] {
        switch self {
        case .netflix: ["netflix"]
        case .disney: ["disney plus", "disney+"]
        case .primeVideo: ["amazon prime video"]
        case .appleTV: ["apple tv", "apple tv+"]
        case .hboMax: ["hbo max", "max"]
        case .hulu: ["hulu"]
        case .paramountPlus: ["paramount plus", "paramount+"]
        case .peacock: ["peacock"]
        case .canalPlus: ["canal+"]
        case .crunchyroll: ["crunchyroll"]
        }
    }

    func isProvider(_ name: String) -> Bool { Self.name(name, startsWithOneOf: providers) }

    /// Canal+ funds most French films, so only its shows are its own.
    private var countsMovies: Bool { self != .canalPlus }

    func made(_ entry: CatalogEntry) -> Bool {
        guard countsMovies || entry.item.kind == .show else { return false }
        return entry.studios.contains { Self.name($0, startsWithOneOf: studios) }
    }

    /// Whole words only.
    private static func name(_ name: String, startsWithOneOf starts: [String]) -> Bool {
        let name = name.lowercased()
        return starts.contains { name == $0 || name.hasPrefix($0 + " ") }
    }
}
