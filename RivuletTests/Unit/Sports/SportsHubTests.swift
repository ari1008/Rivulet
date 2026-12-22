// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class SportsHubTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var follows: SportFollowStore!

    override func setUp() async throws {
        follows = SportFollowStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
    }

    func test_followedCompetitionsComeFirst_andEmptyOnesAreLeftOut() async {
        let hub = await hub(["ligue-1": [event("a", "ligue-1")], "nba": [event("b", "nba")], "nfl": []])
        XCTAssertEqual(hub.sections(sport: nil, follows: follows).map(\.id), ["ligue-1", "nba"])
        follows.toggle(Competition.with(id: "nba")!)
        XCTAssertEqual(hub.sections(sport: nil, follows: follows).map(\.id), ["nba", "ligue-1"])
        XCTAssertEqual(hub.sections(sport: .football, follows: follows).map(\.id), ["ligue-1"])
    }

    func test_highlightsAreTheFollowedTeams() async {
        let mine = event("a", "ligue-1")
        let hub = await hub(["ligue-1": [mine, event("b", "ligue-1", state: .live)]])
        XCTAssertEqual(hub.highlights(follows), [])
        follows.toggle(mine.sides[0].team)
        XCTAssertEqual(hub.highlights(follows).map(\.id), ["a"])
    }

    func test_aSourceThatFailsIsNamed_andTheOthersStillShow() async {
        let hub = await hub(["ligue-1": [event("a", "ligue-1")]], failing: ["nba"])
        XCTAssertEqual(hub.failed, ["nba"])
        XCTAssertEqual(hub.sections(sport: nil, follows: follows).map(\.id), ["ligue-1"])
        XCTAssertFalse(hub.isLoading)
    }

    func test_followsAreSaved() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let team = event("a", "ligue-1").sides[0].team
        SportFollowStore(defaults: defaults).toggle(team)
        XCTAssertTrue(SportFollowStore(defaults: defaults).follows(team))
    }

    func test_theLogRemembersWhoShowedAnEvent() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let event = event("a", "ligue-1")
        let program = UnifiedProgram(id: "p", channelId: "c", title: "Match", startTime: now, endTime: now.addingTimeInterval(7200))
        let shown = Broadcast(channel: UnifiedChannel(id: "c", sourceType: .genericM3U, sourceId: "s", name: "C"), program: program, language: nil)
        BroadcastLog(defaults: defaults).remember(["a": [shown]], of: [event], now: now)
        XCTAssertEqual(BroadcastLog(defaults: defaults).entry(for: "a")?.channelIds, ["c"])
        let later = BroadcastLog(defaults: defaults)
        later.remember([:], of: [], now: now.addingTimeInterval(10 * 86_400))
        XCTAssertNil(later.entry(for: "a"))
    }

    // MARK: Helpers

    private nonisolated struct Feed: SportsFeed {
        let events: [String: [SportEvent]]
        let failing: Set<String>
        func events(in competition: Competition, during span: DateInterval) async throws -> [SportEvent] {
            if failing.contains(competition.id) { throw SportsFeedError.notCovered }
            return events[competition.id] ?? []
        }
    }

    private func hub(_ events: [String: [SportEvent]], failing: Set<String> = []) async -> SportsHub {
        let hub = SportsHub(feed: Feed(events: events, failing: failing), day: now, guide: BroadcastGuide { .init() })
        await hub.show(now)
        return hub
    }

    private func event(_ id: String, _ competition: String, state: SportEvent.State = .scheduled) -> SportEvent {
        let sides = ["\(id)1", "\(id)2"].map {
            SportEvent.Side(team: SportTeam(id: $0, competitionId: competition, name: $0, shortName: $0, logo: nil, color: nil))
        }
        return SportEvent(id: id, competitionId: competition, title: nil, stage: nil, start: now, state: state, clock: nil, sides: sides, isRace: false)
    }
}
