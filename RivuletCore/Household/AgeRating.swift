// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// The age a film's or show's rating asks for, whatever the country: "PG-13", "FR-12", "fr/Tous publics", "TV-MA", "12".
nonisolated enum AgeRating {
    /// The ages a child's profile can be set to.
    static let choices = [6, 8, 10, 12, 14, 16]

    /// Nil when there is no rating, or one not known: a child's profile then hides the title.
    static func age(of rating: String?) -> Int? {
        guard let rating = rating?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !rating.isEmpty else { return nil }
        if let age = named[rating] { return age }
        // "FR-12", "de/16", "GB-PG": a country, then what that country says.
        if let cut = rating.firstIndex(where: { "-/:".contains($0) }), rating.distance(from: rating.startIndex, to: cut) == 2,
           !rating.hasPrefix("pg"), !rating.hasPrefix("tv"), !rating.hasPrefix("nc") {
            return age(of: String(rating[rating.index(after: cut)...]))
        }
        let digits = rating.drop { !$0.isNumber }.prefix { $0.isNumber }
        guard let age = Int(digits), age <= 21 else { return nil }
        // "+12", "12+", "12A", "-12", "FSK 12", "moins de 12 ans", but not a stray number in a sentence.
        let rest = rating.filter { $0.isLetter }
        return rest.count <= 1 || prefixes.contains(where: rating.hasPrefix) ? age : nil
    }

    static func suits(_ rating: String?, age: Int) -> Bool { self.age(of: rating).map { $0 <= age } ?? false }

    private static let prefixes = ["fsk", "moins de", "interdit aux moins de", "déconseillé aux moins de", "from", "ab", "pegi"]

    private static let named: [String: Int] = [
        // United States
        "g": 0, "pg": 8, "pg-13": 13, "r": 17, "nc-17": 18, "x": 18, "xxx": 18,
        "tv-y": 0, "tv-y7": 7, "tv-y7-fv": 7, "tv-g": 0, "tv-pg": 8, "tv-14": 14, "tv-ma": 17,
        // France, Belgium, Spain, Italy, Portugal
        "u": 0, "tp": 0, "tous publics": 0, "tout public": 0, "tous publics avec avertissement": 10, "al": 0, "kt": 0,
        "apta": 0, "t": 0, "todos los públicos": 0, "vm14": 14, "vm18": 18, "m/3": 3, "m/6": 6, "m/12": 12, "m/14": 14, "m/16": 16, "m/18": 18,
        // United Kingdom, Ireland, Australia
        "uc": 0, "12a": 12, "15a": 15, "r18": 18, "m": 15, "ma15+": 15, "r18+": 18, "x18+": 18,
    ]
}
