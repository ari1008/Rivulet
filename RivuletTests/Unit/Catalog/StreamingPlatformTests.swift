// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

final class StreamingPlatformTests: XCTestCase {
    private func platforms(_ studios: String..., kind: MediaKind = .movie) -> [StreamingPlatform] {
        let entry = CatalogFixtures.entry("Title", kind: kind, studios: studios)
        return StreamingPlatform.allCases.filter { $0.made(entry) }
    }

    func test_made_readsTheStudioInAnyCaseAndForm() {
        XCTAssertEqual(platforms("Netflix"), [.netflix])
        XCTAssertEqual(platforms("NETFLIX Animation"), [.netflix])
        XCTAssertEqual(platforms("Amazon MGM Studios"), [.primeVideo])
        XCTAssertEqual(platforms("Apple TV+"), [.appleTV])
        XCTAssertEqual(platforms("Paramount+"), [.paramountPlus])
    }

    func test_made_countsDisneysOwnStudios() {
        for studio in ["Disney+", "Walt Disney Pictures", "Pixar", "Marvel Studios", "Lucasfilm Ltd."] {
            XCTAssertEqual(platforms(studio), [.disney], studio)
        }
    }

    func test_made_matchesWholeWordsAtTheStart() {
        XCTAssertEqual(platforms("Maxim Films", "Hulubaloo", "Paramount Pictures", "Not Netflix"), [])
    }

    func test_made_listsACoproductionUnderBoth() {
        XCTAssertEqual(platforms("Netflix", "Canal+", kind: .show), [.netflix, .canalPlus])
    }

    /// It funds most French films.
    func test_made_leavesCanalPlusFilmsOut() {
        XCTAssertEqual(platforms("Canal+"), [])
    }
}
