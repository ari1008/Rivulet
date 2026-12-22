// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

// Finds words the way Meilisearch does: every word of the query has to match, the last one as a
// prefix, with one typo allowed from 5 letters and two from 9. A wrong first letter counts double.
// https://www.meilisearch.com/docs/learn/relevancy/typo_tolerance_settings

import Foundation

nonisolated struct FuzzyIndex: Sendable {
    /// Text of a document. A match in a lower `field` ranks higher.
    struct Text {
        let value: String
        let field: UInt8
    }

    struct Match: Equatable, Sendable {
        let document: Int
        /// Typos over all the query's words.
        var typos: Int
        /// The least important field a word was found in.
        var field: UInt8
    }

    private struct Posting {
        let document: Int32
        let field: UInt8
    }

    /// Unique words in order, so the words sharing a first letter are one range.
    private let words: [[UInt16]]
    private let postings: [[Posting]]

    init(_ documents: [[Text]]) {
        var byWord: [String: [Posting]] = [:]
        // Actors come back title after title, and taking a name apart is the slow part.
        var known: [String: Set<String>] = [:]
        func words(_ text: String) -> Set<String> {
            if let words = known[text] { return words }
            let words = Self.indexedWords(text)
            known[text] = words
            return words
        }
        for (document, texts) in documents.enumerated() {
            var best: [String: UInt8] = [:]
            for text in texts {
                for word in words(text.value) { best[word] = min(best[word] ?? .max, text.field) }
            }
            for (word, field) in best { byWord[word, default: []].append(Posting(document: Int32(document), field: field)) }
        }
        let sorted = byWord.map { (Array($0.key.utf16), $0.value) }.sorted { $0.0.lexicographicallyPrecedes($1.0) }
        self.words = sorted.map(\.0)
        postings = sorted.map(\.1)
    }

    /// Documents holding every word of `query`, unordered. Fields past `maxField` are not looked at.
    func matches(_ query: String, maxField: UInt8 = .max) -> [Match] {
        let terms = Self.normalized(query).split(separator: " ").map { Array($0.utf16) }
        var found: [Int32: Match]?
        for (index, term) in terms.enumerated() {
            if Task.isCancelled { return [] }
            let hits = documents(for: term, isPrefix: index == terms.count - 1, maxField: maxField)
            guard let previous = found else { found = hits; continue }
            found = previous.reduce(into: [:]) { both, entry in
                guard let hit = hits[entry.key] else { return }
                both[entry.key] = Match(document: hit.document, typos: entry.value.typos + hit.typos,
                                        field: max(entry.value.field, hit.field))
            }
        }
        return found.map { Array($0.values) } ?? []
    }

    /// Each document's best match for one word.
    private func documents(for term: [UInt16], isPrefix: Bool, maxField: UInt8) -> [Int32: Match] {
        let allowed = Self.allowedTypos(length: term.count)
        var found: [Int32: Match] = [:]
        for index in candidates(for: term, allowedTypos: allowed) {
            guard let typos = Self.typos(term, in: words[index], isPrefix: isPrefix, limit: allowed) else { continue }
            for posting in postings[index] where posting.field <= maxField {
                let match = Match(document: Int(posting.document), typos: typos, field: posting.field)
                if let best = found[posting.document], (best.typos, best.field) <= (typos, posting.field) { continue }
                found[posting.document] = match
            }
        }
        return found
    }

    /// With fewer than two typos allowed the first letter has to be right, so only its words are read.
    private func candidates(for term: [UInt16], allowedTypos: Int) -> Range<Int> {
        guard allowedTypos < 2, let first = term.first else { return words.indices }
        return firstIndex { $0[0] >= first }..<firstIndex { $0[0] > first }
    }

    private func firstIndex(where isAtOrPast: ([UInt16]) -> Bool) -> Int {
        var low = 0
        var high = words.count
        while low < high {
            let middle = (low + high) / 2
            if isAtOrPast(words[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }

    // MARK: - Words

    /// `SearchRank.normalized`, with the ligatures typed as two letters ("cœur" is "coeur").
    static func normalized(_ text: String) -> String {
        SearchRank.normalized(text.lowercased().replacingOccurrences(of: "œ", with: "oe").replacingOccurrences(of: "æ", with: "ae"))
    }

    /// The words of `text`, those after an apostrophe on their own too ("L'Odyssée" is found by
    /// "odyssee"), and each two neighbours joined ("Spider-Man" is found by "spiderman").
    static func indexedWords(_ text: String) -> Set<String> {
        let whole = normalized(text).split(separator: " ").map(String.init)
        var words = Set(whole).union(zip(whole, whole.dropFirst()).map { $0 + $1 })
        if text.contains(where: { $0 == "'" || $0 == "’" }) {
            let apart = text.replacingOccurrences(of: "'", with: " ").replacingOccurrences(of: "’", with: " ")
            words.formUnion(normalized(apart).split(separator: " ").map(String.init))
        }
        return words
    }

    // MARK: - Typos

    static func allowedTypos(length: Int) -> Int {
        switch length {
        case ..<5: 0
        case ..<9: 1
        default: 2
        }
    }

    /// How many typos turn `term` into `word`, or into a start of it for a prefix; nil past `limit`.
    /// A typo is a letter added, missing, changed, or swapped with its neighbour.
    static func typos(_ term: [UInt16], in word: [UInt16], isPrefix: Bool, limit: Int) -> Int? {
        guard !term.isEmpty, !word.isEmpty, word.count >= term.count - limit else { return nil }
        guard isPrefix || word.count <= term.count + limit else { return nil }
        if word.starts(with: term), isPrefix || word.count == term.count { return 0 }
        guard limit > 0 else { return nil }
        let firstLetterCost = term[0] == word[0] ? 0 : 1
        guard firstLetterCost < limit else { return nil }

        // Letters past this can only add typos.
        let width = min(word.count, term.count + limit)
        var beforePrevious = [Int](repeating: 0, count: width + 1)
        var previous = Array(0...width)
        var current = previous
        for i in 1...term.count {
            current[0] = i
            var rowBest = i
            for j in 1...width {
                var cost = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (term[i - 1] == word[j - 1] ? 0 : 1))
                if i > 1, j > 1, term[i - 1] == word[j - 2], term[i - 2] == word[j - 1] {
                    cost = min(cost, beforePrevious[j - 2] + 1)
                }
                current[j] = cost
                rowBest = min(rowBest, cost)
            }
            if rowBest > limit { return nil }
            (beforePrevious, previous, current) = (previous, current, beforePrevious)
        }
        let distance = (isPrefix ? previous.min() ?? .max : previous[width]) + firstLetterCost
        return distance <= limit ? distance : nil
    }
}
