// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// The station inside a name some guides dress up: "Canal ESPN (Argentina)", "São Paulo/SP  Globo",
/// "[121] Discovery Channel HD", "EN: MBC Action", "Canal 13 de Argentina (El Trece)".
nonisolated enum GuideName {
    /// The plainer names of a channel from the guide of `country`, the likeliest first. Empty for a plain name.
    static func plainNames(of name: String, in country: String) -> [String] {
        let text = name.replacing(mark, with: "", maxReplacements: 1)
        var main = text, inner: String?
        if let brackets = text.firstMatch(of: brackets) {
            main = String(brackets.1)
            inner = String(brackets.2)
        }
        if let place = inner.map(folded), let named = regions[place] {
            // The feed of a neighbour is not this country's.
            guard named == country else { return [] }
            inner = nil
        } else if inner.map(folded) == "latinoamerica" {
            inner = nil
        }
        if let ending = main.firstMatch(of: ofCountry), let named = regions[folded(String(ending.2))] {
            guard named == country else { return [] }
            main = String(ending.1)
        }
        let bare = main.replacing(canal, with: "", maxReplacements: 1)
        // "Canal 9" is a name; the "Canal" of "Canal ESPN" is not part of one.
        let names = [bare != main && bare.contains(where: \.isLetter) ? bare : nil, main, inner].compactMap(\.self)
        return names.filter { $0 != name }
    }

    private static func folded(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    // A channel number, a language or a Brazilian city, before the name.
    private static let mark = /^\s*(?:\[\d+\]|(?:en|ar):|[^\/()]+\/[A-Z]{2}\s)\s*/.ignoresCase()
    private static let brackets = /^(.+?)\s*\(([^()]+)\)\s*(?:HD)?\s*$/
    private static let ofCountry = /^(.+\d)\s+de\s+(.+)$/
    private static let canal = /^Canal\s+(?=\w)/

    /// Countries by their Spanish name: the guides that say theirs are Latin American.
    private static let regions: [String: String] = {
        let spanish = Locale(identifier: "es")
        let named = Locale.Region.isoRegions.filter { $0.identifier.count == 2 }.compactMap { region in
            spanish.localizedString(forRegionCode: region.identifier).map { (folded($0), region.identifier.lowercased()) }
        }
        return Dictionary(named, uniquingKeysWith: { first, _ in first })
    }()
}
