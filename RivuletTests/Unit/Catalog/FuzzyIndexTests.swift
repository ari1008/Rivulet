// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

final class FuzzyIndexTests: XCTestCase {
    private func found(_ query: String, in titles: [String]) -> Set<String> {
        let index = FuzzyIndex(titles.map { [FuzzyIndex.Text(value: $0, field: 0)] })
        return Set(index.matches(query).map { titles[$0.document] })
    }

    private func typos(_ term: String, _ word: String, isPrefix: Bool = false, limit: Int = 2) -> Int? {
        FuzzyIndex.typos(Array(term.utf16), in: Array(word.utf16), isPrefix: isPrefix, limit: limit)
    }

    func test_typos_countsEachKindOfMistakeOnce() {
        XCTAssertEqual(typos("inception", "inception"), 0)
        XCTAssertEqual(typos("incepton", "inception"), 1, "missing letter")
        XCTAssertEqual(typos("inceeption", "inception"), 1, "extra letter")
        XCTAssertEqual(typos("inceptian", "inception"), 1, "wrong letter")
        XCTAssertEqual(typos("incpetion", "inception"), 1, "swapped letters")
        XCTAssertNil(typos("xxxeption", "inception"))
    }

    func test_typos_aWrongFirstLetterCountsDouble() {
        XCTAssertEqual(typos("anception", "inception"), 2)
        XCTAssertNil(typos("anception", "inception", limit: 1))
    }

    func test_typos_prefixComparesWithTheStartOfTheWord() {
        XCTAssertEqual(typos("interst", "interstellar", isPrefix: true), 0)
        XCTAssertEqual(typos("intrest", "interstellar", isPrefix: true), 1)
        XCTAssertNil(typos("interst", "interstellar"))
    }

    func test_allowedTypos_followsTheWordsLength() {
        XCTAssertEqual([4, 5, 8, 9].map(FuzzyIndex.allowedTypos(length:)), [0, 1, 1, 2])
    }

    func test_matches_findsATitleAsItIsTyped() {
        let titles = ["Interstellar", "Inception", "Alien"]
        XCTAssertEqual(found("in", in: titles), ["Interstellar", "Inception"])
        XCTAssertEqual(found("inter", in: titles), ["Interstellar"])
        XCTAssertEqual(found("intersetllar", in: titles), ["Interstellar"])
    }

    func test_matches_needsEveryWord_andOnlyTheLastMayBeUnfinished() {
        let titles = ["The Dark Knight", "Dark", "Knight Rider"]
        XCTAssertEqual(found("dark kni", in: titles), ["The Dark Knight"])
        XCTAssertEqual(found("dar knight", in: titles), [])
    }

    func test_matches_shortWordsGetNoTypo() {
        XCTAssertEqual(found("dume", in: ["Dune"]), [])
    }

    func test_matches_frenchSpellings() {
        XCTAssertEqual(found("odyssee", in: ["L'Odyssée"]), ["L'Odyssée"])
        XCTAssertEqual(found("l'odyssée", in: ["L’Odyssée"]), ["L’Odyssée"])
        XCTAssertEqual(found("coeur", in: ["Cœurs perdus"]), ["Cœurs perdus"])
    }

    func test_matches_joinedWords() {
        XCTAssertEqual(found("spiderman", in: ["Spider-Man: No Way Home"]), ["Spider-Man: No Way Home"])
    }

    func test_matches_keepsTheMostImportantField() {
        let index = FuzzyIndex([[.init(value: "Milk", field: 0), .init(value: "Harvey Milk", field: 1)],
                                [.init(value: "Up", field: 0), .init(value: "Milk", field: 1)]])
        XCTAssertEqual(index.matches("milk").sorted { $0.document < $1.document },
                       [.init(document: 0, typos: 0, field: 0), .init(document: 1, typos: 0, field: 1)])
        XCTAssertEqual(index.matches("milk", maxField: 0).map(\.document), [0])
    }

    func test_matches_nothingForAnEmptyQueryOrIndex() {
        XCTAssertEqual(found("  ", in: ["Dune"]), [])
        XCTAssertEqual(found("dune", in: []), [])
    }
}
