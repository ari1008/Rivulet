// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Phrases to look for together in a text. Trying them one by one is what made a big guide slow,
/// so each word of the text only meets the phrases that begin with it.
nonisolated struct PhraseSet: Sendable {
    private let byFirstWord: [Substring: [String]]

    /// Phrases are folded words, as `TeamNames.folded` writes them.
    init(_ phrases: [String]) {
        byFirstWord = Dictionary(grouping: Set(phrases)) { $0.prefix { $0 != " " } }
    }

    /// The words a text must have one of to spell a phrase.
    var firstWords: some Sequence<Substring> { byFirstWord.keys }

    /// Whether whole words of `text`, which comes from `TeamNames.searchable`, spell one of the phrases.
    func appears(in text: String) -> Bool {
        text.split(separator: " ").contains { word in
            byFirstWord[word]?.contains { $0.utf8.count == word.utf8.count || text.contains(" \($0) ") } ?? false
        }
    }
}
