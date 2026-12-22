// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class SportEventSectionTests: XCTestCase {
    private let recap = EventRecap(
        moments: [.init(id: "1", kind: .score, clock: "12'", player: "Mbappé", isHome: true),
                  .init(id: "2", kind: .redCard, clock: "80'", player: nil, isHome: false)],
        figures: [.init(kind: .shots, home: "9", away: "4")])

    func test_aFinishedMatchTellsWhatHappened() {
        let sections = SportEventSection.sections(for: match(.finished), recap: recap, broadcasts: [], hidesScore: false)
        XCTAssertEqual(sections.map(\.lines.count), [2, 2, 1], "moments, periods, figures")
        XCTAssertEqual(sections[0].lines[0].leading, "12'  Mbappé")
        XCTAssertEqual(sections[0].lines[1].trailing, "80'")
        XCTAssertEqual(sections[0].lines[1].leading, "")
        XCTAssertEqual(sections[2].lines[0].leading, "9")
        XCTAssertEqual(sections[2].lines[0].trailing, "4")
    }

    func test_aHiddenScoreKeepsTheRecapSecret() {
        let event = match(.finished).withoutResult
        XCTAssertTrue(SportEventSection.sections(for: event, recap: recap, broadcasts: [], hidesScore: true).isEmpty)
    }

    func test_aMatchToComeHasNothingToTell() {
        XCTAssertTrue(SportEventSection.sections(for: match(.scheduled), recap: EventRecap(), broadcasts: [], hidesScore: false).isEmpty)
    }

    private func match(_ state: SportEvent.State) -> SportEvent {
        func side(_ name: String, _ score: String, _ periods: [String]) -> SportEvent.Side {
            .init(team: SportTeam(id: name, competitionId: "c", name: name, shortName: name, logo: nil, color: nil),
                  score: score, periods: periods)
        }
        return SportEvent(id: "e", competitionId: "c", title: nil, stage: nil, start: Date(), state: state, clock: nil,
                          sides: [side("PSG", "2", ["1", "1"]), side("OM", "0", ["0", "0"])], isRace: false)
    }
}
