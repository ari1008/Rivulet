// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class SportsFeedTests: XCTestCase {
    private let ligue1 = Competition.with(id: "ligue-1")!

    func test_espnPutsTheHomeTeamFirst_andSkipsWhatItCannotRead() throws {
        let json = """
        {"events": [
          {"id": "1", "date": "2026-12-12T16:15Z", "competitions": [{"id": "1", "status": {"type": {"state": "post"}}, "competitors": [
            {"homeAway": "away", "score": "0", "winner": false, "team": {"id": "6851", "displayName": "Paris FC"}},
            {"homeAway": "home", "score": {"displayValue": "2"}, "winner": true, "team": {"id": "160", "displayName": "Paris Saint-Germain", "shortDisplayName": "PSG"}}]}]},
          {"id": 7}, {"id": "2", "competitions": []}]}
        """
        let board = try JSONDecoder().decode(ESPN.Board.self, from: Data(json.utf8))
        let events = board.events.elements.flatMap { ESPNFeed.events($0, competition: ligue1) }
        XCTAssertEqual(events.map(\.name), ["PSG – Paris FC"])
        XCTAssertEqual(events[0].sides.map(\.score), ["2", "0"])
        XCTAssertEqual(events[0].state, .finished)
        XCTAssertEqual(events[0].home?.team.id, "espn/soccer/160")
    }

    func test_aComingMatchHasNoScore() throws {
        let json = """
        {"id": "1", "date": "2027-01-03T19:45Z", "competitions": [{"status": {"type": {"state": "pre"}}, "competitors": [
          {"homeAway": "home", "score": "0", "team": {"id": "1"}}, {"homeAway": "away", "score": "0", "team": {"id": "2"}}]}]}
        """
        let event = try JSONDecoder().decode(ESPN.Event.self, from: Data(json.utf8))
        XCTAssertEqual(ESPNFeed.events(event, competition: ligue1).first?.sides.map(\.score), [nil, nil])
    }

    /// 01:00 in Paris is still the day before in New York, where ESPN files its games.
    func test_aParisDayCoversTwoOfESPNsDays() {
        let day = DateInterval(start: ESPNFeed.date("2026-12-21T23:00Z")!, duration: 86_400)
        XCTAssertEqual(ESPNFeed.dateQueries(for: day, wholeMonths: false), ["20261221", "20261222"])
        XCTAssertEqual(ESPNFeed.dateQueries(for: day, wholeMonths: true), ["202612"])
    }

    func test_sportsDBTellsPlayedFromComing() throws {
        let json = """
        {"events": [
          {"idEvent": "1", "strTimestamp": "2026-12-22T19:00:00", "strTime": "19:00:00", "idHomeTeam": "1", "strHomeTeam": "HBC Nantes", "idAwayTeam": "2", "strAwayTeam": "Paris Saint-Germain Handball"},
          {"idEvent": "2", "strTimestamp": "2026-12-20T19:00:00", "strTime": "19:00:00", "idHomeTeam": "1", "strHomeTeam": "HBC Nantes", "idAwayTeam": "2", "strAwayTeam": "X", "intHomeScore": "32", "intAwayScore": "26"}]}
        """
        let answer = try JSONDecoder().decode(SportsDBFeed.Answer.self, from: Data(json.utf8))
        let now = ESPNFeed.date("2026-12-22T10:00Z")!
        let events = answer.events!.compactMap { SportsDBFeed.event($0, Competition.with(id: "starligue")!, now: now) }
        XCTAssertEqual(events.map(\.state), [.scheduled, .finished])
        XCTAssertEqual(events[0].away?.team.shortName, "Paris Saint-Germain")
        XCTAssertEqual(events[1].home?.isWinner, true)
    }

    func test_requestsAreSharedAndKept() async throws {
        let calls = Counter()
        let http = SportsHTTP { url in
            await calls.add()
            return (Data("[1]".utf8), URLResponse(url: url, mimeType: nil, expectedContentLength: 0, textEncodingName: nil))
        }
        let url = URL(string: "https://example.com")!
        async let first = http.json([Int].self, from: url, maxAge: 60)
        async let second = http.json([Int].self, from: url, maxAge: 60)
        _ = try await (first, second)
        _ = try await http.json([Int].self, from: url, maxAge: 60)
        let count = await calls.count
        XCTAssertEqual(count, 1)
    }

    private actor Counter {
        var count = 0
        func add() { count += 1 }
    }
    func test_liveClocksNameThePeriod() throws {
        func clock(_ json: String, _ competition: String) throws -> String? {
            let status = try JSONDecoder().decode(ESPN.Status.self, from: Data(json.utf8))
            return ESPNFeed.clock(status, in: try XCTUnwrap(Competition.with(id: competition)))
        }
        let playing = #"{"displayClock": "8:01", "period": 2, "type": {"name": "STATUS_IN_PROGRESS", "state": "in", "shortDetail": "8:01 - 2nd"}}"#
        XCTAssertEqual(try clock(playing, "nba"), "Q2 8:01")
        XCTAssertEqual(try clock(playing, "ncaa-basketball"), "H2 8:01")
        let breakTime = #"{"displayClock": "0.0", "period": 3, "type": {"name": "STATUS_END_PERIOD", "state": "in", "shortDetail": "End of 3rd"}}"#
        XCTAssertEqual(try clock(breakTime, "nba"), "End of Q3")
        let football = #"{"displayClock": "63'", "period": 2, "type": {"name": "STATUS_SECOND_HALF", "state": "in", "shortDetail": "63'"}}"#
        XCTAssertEqual(try clock(football, "ligue-1"), "63'")
    }

}
