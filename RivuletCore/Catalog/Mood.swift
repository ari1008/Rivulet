// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// What someone feels like watching, guessed from a title's genres. It is a rule of thumb: servers say
/// what a title is about, not how it feels.
nonisolated enum Mood: String, CaseIterable, Sendable {
    case laugh, family, thrill, action, romance, cry, escape, learn

    var title: String {
        switch self {
        case .laugh: String(localized: "For a Laugh")
        case .family: String(localized: "For the Whole Family")
        case .thrill: String(localized: "For a Good Scare")
        case .action: String(localized: "For an Adrenaline Rush")
        case .romance: String(localized: "For Romance")
        case .cry: String(localized: "For a Good Cry")
        case .escape: String(localized: "To Get Away from It All")
        case .learn: String(localized: "To Learn Something")
        }
    }

    func suits(_ genres: Set<Genre>) -> Bool {
        switch self {
        // A comedy drama or a horror comedy is not what someone after a laugh expects.
        case .laugh: genres.contains(.comedy) && genres.isDisjoint(with: [.drama, .horror])
        case .family: genres.contains(.family) && genres.isDisjoint(with: [.horror, .thriller])
        case .thrill: !genres.isDisjoint(with: [.horror, .thriller])
        case .action: genres.contains(.action)
        case .romance: genres.contains(.romance)
        // Drama alone, or with romance or war.
        case .cry: genres.contains(.drama) && genres.isDisjoint(with: [.comedy, .action, .crime, .thriller, .horror, .scienceFiction, .fantasy])
        case .escape: !genres.isDisjoint(with: [.adventure, .fantasy, .scienceFiction])
        case .learn: !genres.isDisjoint(with: [.documentary, .history])
        }
    }

    /// The genres moods are told by. Servers write them in the library's own language: English, French
    /// and German are known, and a library in another language makes no moods.
    enum Genre: Sendable {
        case action, adventure, comedy, crime, documentary, drama, family, fantasy, history, horror, romance, scienceFiction, thriller

        private static let names: [String: Set<Genre>] = [
            "action": [.action], "adventure": [.adventure], "aventure": [.adventure], "abenteuer": [.adventure],
            "action & adventure": [.action, .adventure], "action/adventure": [.action, .adventure],
            "comedy": [.comedy], "comedie": [.comedy], "komodie": [.comedy],
            "crime": [.crime], "policier": [.crime], "krimi": [.crime],
            "documentary": [.documentary], "documentaire": [.documentary], "dokumentarfilm": [.documentary],
            "drama": [.drama], "drame": [.drama],
            "family": [.family], "familial": [.family], "famille": [.family], "familie": [.family],
            "kids": [.family], "children": [.family], "enfants": [.family], "kinder": [.family],
            "fantasy": [.fantasy], "fantastique": [.fantasy],
            "history": [.history], "histoire": [.history], "historique": [.history], "historie": [.history],
            "horror": [.horror], "horreur": [.horror], "epouvante-horreur": [.horror],
            "romance": [.romance], "liebesfilm": [.romance],
            "science fiction": [.scienceFiction], "science-fiction": [.scienceFiction], "sci-fi": [.scienceFiction],
            "sci-fi & fantasy": [.scienceFiction, .fantasy], "science-fiction & fantastique": [.scienceFiction, .fantasy],
            "thriller": [.thriller], "suspense": [.thriller]
        ]

        static func named(_ names: [String]) -> Set<Genre> {
            names.reduce(into: []) { found, name in
                found.formUnion(self.names[name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()] ?? [])
            }
        }
    }
}
