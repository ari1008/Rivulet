// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class MatchSpotlightTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let hour: TimeInterval = 3600

    private func event(_ id: String, _ state: SportEvent.State, in hours: Double, isRace: Bool = false) -> SportEvent {
        func side(_ name: String, _ score: String) -> SportEvent.Side {
            SportEvent.Side(team: SportTeam(id: name, competitionId: "nba", name: name, shortName: name, logo: nil, color: nil),
                            score: state == .scheduled ? nil : score)
        }
        return SportEvent(id: id, competitionId: "nba", title: nil, stage: nil, start: now.addingTimeInterval(hours * hour), state: state,
                          clock: nil, sides: [side("A", "2"), side("B", "1")], isRace: isRace)
    }

    private func pick(_ events: SportEvent...) -> String? { MatchSpotlight.pick(from: events, now: now)?.id }

    func test_theMatchBeingPlayedWins() {
        XCTAssertEqual(pick(event("next", .scheduled, in: 2), event("live", .live, in: -1), event("last", .finished, in: -5)), "live")
    }

    func test_aFreshResultStaysThenTheNextMatchComes() {
        XCTAssertEqual(pick(event("last", .finished, in: -5), event("next", .scheduled, in: 48)), "last")
        XCTAssertEqual(pick(event("last", .finished, in: -20), event("later", .scheduled, in: 90), event("next", .scheduled, in: 48)), "next")
    }

    func test_outOfSeasonTheLastResultIsLeft() {
        XCTAssertEqual(pick(event("old", .finished, in: -900), event("last", .finished, in: -400), event("off", .postponed, in: 4)), "last")
        XCTAssertNil(pick(event("race", .live, in: 0, isRace: true)))
    }

    func test_liveComesFirstAndAMatchBetweenTwoFollowedTeamsShowsOnce() {
        let live = event("live", .live, in: -2), soon = event("soon", .scheduled, in: 1), far = event("far", .scheduled, in: 50)
        XCTAssertEqual(MatchSpotlight.ordered([far, soon, live, soon], now: now).map(\.id), ["live", "soon", "far"])
    }

    func test_refreshesGoToTheMatchesBeingPlayed() {
        func wait(_ events: SportEvent...) -> TimeInterval { MatchSpotlight.nextLook(after: events, now: now).timeIntervalSince(now) }
        XCTAssertEqual(wait(event("live", .live, in: -1), event("far", .scheduled, in: 50)), 600)
        XCTAssertEqual(wait(event("soon", .scheduled, in: 1)), hour + 60)
        XCTAssertEqual(wait(event("far", .scheduled, in: 50)), 6 * hour)
        XCTAssertEqual(wait(), 6 * hour)
    }

    func test_scoreLine() {
        XCTAssertEqual(MatchScore(event("e", .finished, in: -3)).line, "2 – 1")
        XCTAssertNil(MatchScore(event("e", .scheduled, in: 3)).line)
        XCTAssertEqual(MatchScore(event("e", .postponed, in: 3)).phase, .finished)
    }

    func test_theWidgetKeepsHiddenScoresHidden() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TeamWidgetStore(folder: folder)
        XCTAssertEqual(store.read(), TeamWidgetState())
        let state = TeamWidgetState(teams: event("e", .live, in: 0).sides.map(\.team), hidesScores: true, revealed: ["seen"])
        try store.write(state)
        XCTAssertEqual(store.read(), state)
        XCTAssertNil(state.shown(event("e", .live, in: 0)).home?.score)
        XCTAssertEqual(state.shown(event("seen", .live, in: 0)).home?.score, "2")
    }
}
