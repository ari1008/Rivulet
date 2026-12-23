// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import NaturalLanguage

/// Languages as the sources write them, to and from ISO 639-1.
nonisolated enum SubtitleLanguageName {
    /// What the search can be asked for besides the person's own language.
    static let common = ["en", "fr", "es", "de", "it", "pt", "nl", "pl", "ru", "uk", "tr", "ar", "he", "el", "ro", "hu", "cs",
                         "sv", "no", "da", "fi", "ja", "ko", "zh", "vi", "th", "id", "hi"]

    private static let english = Locale(identifier: "en")

    /// "fr" → "french".
    static func english(_ alpha2: String) -> String? {
        english.localizedString(forLanguageCode: alpha2)?.lowercased()
    }

    /// "FR", "fra", "French" → "fr".
    static func alpha2(_ name: String?) -> String? {
        guard let name = name?.lowercased(), !name.isEmpty else { return nil }
        if let known = common.first(where: { english($0) == name }) { return known }
        // "pt-br", "br_fr": the first part is the language.
        let code = String(name.prefix { $0.isLetter })
        guard (2...3).contains(code.count) else { return nil }
        return Locale.LanguageCode(code).identifier(.alpha2)
    }

    /// The language as the person's device names it.
    static func display(_ alpha2: String) -> String {
        Locale.current.localizedString(forLanguageCode: alpha2)?.localizedCapitalized ?? alpha2.uppercased()
    }

    /// From what the text says, else from "Movie.fr.srt".
    static func detect(fileName: String, text: String?) -> String? {
        if let text {
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(String(text.prefix(20_000)))
            if let (language, certainty) = recognizer.languageHypotheses(withMaximum: 1).first, certainty > 0.7,
               let code = alpha2(language.rawValue) { return code }
        }
        let marks: Set = ["forced", "sdh", "cc", "hi", "full", "default"]
        let parts = (fileName as NSString).deletingPathExtension.lowercased().split { !$0.isLetter }.map(String.init)
        guard parts.count > 1, let last = parts.last(where: { !marks.contains($0) }) else { return nil }
        return common.first { $0 == last || english($0) == last || Locale.LanguageCode($0).identifier(.alpha3) == last }
    }
}
