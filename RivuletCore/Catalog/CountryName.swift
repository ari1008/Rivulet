// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Servers name a title's countries in words, in the library's language. The region code behind them
/// puts "France" and "Frankreich" together, and lets the app show the name in its own language.
nonisolated enum CountryName {
    /// Nil for a name that is no country today ("Soviet Union").
    static func code(_ name: String) -> String? {
        let key = folded(name)
        return key.count == 2 && codes.values.contains(key.uppercased()) ? key.uppercased() : codes[key]
    }

    static func title(_ code: String) -> String {
        Locale.current.localizedString(forRegionCode: code) ?? code
    }

    private static let codes: [String: String] = {
        var codes: [String: String] = [:]
        // English last, so it wins where two languages disagree.
        for locale in ["de", "fr", "en"].map(Locale.init(identifier:)) {
            for region in Locale.Region.isoRegions where region.identifier.count == 2 {
                if let name = locale.localizedString(forRegionCode: region.identifier) { codes[folded(name)] = region.identifier }
            }
        }
        // TMDB's names, where they differ.
        for (name, code) in ["united states of america": "US", "usa": "US", "great britain": "GB", "uk": "GB",
                             "czech republic": "CZ", "hong kong": "HK", "macao": "MO", "turkey": "TR", "west germany": "DE"] {
            codes[name] = code
        }
        return codes
    }()

    private static func folded(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
    }
}
