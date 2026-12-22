// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class ScoreGuardTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "ScoreGuardTests")
        defaults.removePersistentDomain(forName: "ScoreGuardTests")
    }

    private func event(_ state: SportEvent.State, isRace: Bool = false) -> SportEvent {
        func side(_ name: String, _ score: String, wins: Bool) -> SportEvent.Side {
            let team = SportTeam(id: name, competitionId: "c", name: name, shortName: name, logo: nil, color: nil)
            return SportEvent.Side(team: team, score: score, isWinner: wins, periods: ["1", "2"])
        }
        return SportEvent(id: "e", competitionId: "c", title: "Cup", stage: "Final", start: Date(), state: state, clock: "104'",
                          sides: [side("A", "3", wins: true), side("B", "2", wins: false)], isRace: isRace)
    }

    func test_offShowsEverything() {
        XCTAssertEqual(ScoreGuard(defaults: defaults).shown(event(.finished)).home?.score, "3")
    }

    func test_nothingOfTheResultIsLeft() {
        let scores = ScoreGuard(defaults: defaults)
        scores.isOn = true
        for state in [SportEvent.State.live, .finished] {
            let shown = scores.shown(event(state))
            XCTAssertEqual(shown.sides.map(\.team.id), ["A", "B"])
            XCTAssertTrue(shown.sides.allSatisfy { $0.score == nil && !$0.isWinner && $0.periods.isEmpty })
            XCTAssertNil(shown.clock)
            XCTAssertEqual(shown.state, state)
        }
    }

    func test_aRaceLosesItsClassification() {
        let scores = ScoreGuard(defaults: defaults)
        scores.isOn = true
        let shown = scores.shown(event(.finished, isRace: true))
        XCTAssertTrue(shown.sides.isEmpty)
        XCTAssertEqual(shown.name, "Cup · Final")
    }

    func test_aMatchToComeHidesNothing() {
        let scores = ScoreGuard(defaults: defaults)
        scores.isOn = true
        XCTAssertFalse(scores.hides(event(.scheduled)))
    }

    func test_aRevealedScoreStaysRevealedAfterARestart() {
        let scores = ScoreGuard(defaults: defaults)
        scores.isOn = true
        scores.reveal("e")
        XCTAssertFalse(ScoreGuard(defaults: defaults).hides(event(.finished)))
        scores.hideAgain("e")
        XCTAssertTrue(ScoreGuard(defaults: defaults).hides(event(.finished)))
    }

    func test_oldEventsAreForgotten() {
        let scores = ScoreGuard(defaults: defaults)
        scores.reveal("old", now: Date(timeIntervalSinceNow: -90 * 86_400))
        scores.reveal("new")
        XCTAssertEqual(Set((defaults.dictionary(forKey: ScoreGuard.revealedKey) ?? [:]).keys), ["new"])
    }
}
