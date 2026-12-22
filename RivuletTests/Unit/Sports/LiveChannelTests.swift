// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class LiveChannelTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func test_aLiveMatchPlaysItsFirstChannel() {
        let shown = [broadcast("fr", from: -60, to: 60), broadcast("en", from: -60, to: 60)]
        XCTAssertEqual(match(.live).liveChannel(among: shown, at: now)?.id, "fr")
    }

    func test_onlyALiveMatchPlays() {
        let shown = [broadcast("fr", from: -60, to: 60)]
        for state in [SportEvent.State.scheduled, .finished, .postponed] {
            XCTAssertNil(match(state).liveChannel(among: shown, at: now))
        }
        XCTAssertNil(match(.live).liveChannel(among: [], at: now))
    }

    func test_aChannelOnAirGoesBeforeOneThatJoinsLater() {
        let shown = [broadcast("later", from: 10, to: 90), broadcast("on", from: -30, to: 90)]
        XCTAssertEqual(match(.live).liveChannel(among: shown, at: now)?.id, "on")
    }

    func test_extraTimeStillPlaysTheChannelWhoseListingIsOver() {
        XCTAssertEqual(match(.live).liveChannel(among: [broadcast("fr", from: -120, to: -5)], at: now)?.id, "fr")
    }

    private func match(_ state: SportEvent.State) -> SportEvent {
        SportEvent(id: "m", competitionId: "ligue-1", title: nil, stage: nil, start: now, state: state, clock: nil, sides: [], isRace: false)
    }

    private func broadcast(_ id: String, from start: Double, to end: Double) -> Broadcast {
        Broadcast(channel: UnifiedChannel(id: id, sourceType: .xtream, sourceId: "s", name: id),
                  program: UnifiedProgram(id: id, channelId: id, title: id, startTime: now.addingTimeInterval(start * 60),
                                          endTime: now.addingTimeInterval(end * 60)),
                  language: nil)
    }
}
