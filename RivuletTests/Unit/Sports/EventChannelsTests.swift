// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class EventChannelsTests: XCTestCase {
    private let kickOff = Date(timeIntervalSince1970: 1_800_000_000)

    private func channel(_ name: String, folder: String? = nil) -> UnifiedChannel {
        UnifiedChannel(id: name, sourceType: .xtream, sourceId: "s", name: name, groupTitle: folder)
    }

    private func bowl(on networks: [String]) -> SportEvent {
        let sides = [("Tulane Green Wave", "Tulane"), ("Wyoming Cowboys", "Wyoming")].map {
            SportEvent.Side(team: SportTeam(id: $0.0, competitionId: "ncaa-football", name: $0.0, shortName: $0.1, logo: nil, color: nil))
        }
        return SportEvent(id: "m", competitionId: "ncaa-football", title: nil, stage: nil, start: kickOff, state: .live,
                          clock: nil, sides: sides, isRace: false, networks: networks)
    }

    private func shown(_ event: SportEvent, on channels: [UnifiedChannel], besides known: [Broadcast] = [], at now: Date? = nil) -> [String] {
        EventChannels(channels: channels).broadcasts(of: [event], besides: ["m": known], now: now ?? kickOff)["m"]?.map(\.channel.name) ?? []
    }

    func test_theAnnouncedBroadcasterIsTheAmericanStation_inItsBestPicture() {
        let channels = [channel("NL| ESPN"), channel("US| ESPN HD"), channel("US| ESPN FHD"), channel("US| ESPN 2 HD")]
        XCTAssertEqual(shown(bowl(on: ["ESPN"]), on: channels), ["US| ESPN FHD"])
        XCTAssertEqual(shown(bowl(on: ["ESPN"]), on: [channel("NL| ESPN")]), [])
        XCTAssertEqual(shown(bowl(on: ["ESPN"]), on: [channel("ESPN HD", folder: "US| SPORTS")]), ["ESPN HD"])
    }

    func test_theSourcesShortNamesAreUnderstood() {
        let channels = [channel("US| USA NETWORK"), channel("US| FOX SPORTS 1"), channel("US| CBS SPORTS NETWORK")]
        XCTAssertEqual(shown(bowl(on: ["USA Net", "FS1", "CBSSN"]), on: channels), channels.map(\.name))
    }

    func test_aStationTheGuideFoundIsNotRepeated() {
        let espn = channel("US| ESPN HD"), event = bowl(on: ["ESPN"])
        XCTAssertEqual(shown(event, on: [espn], besides: [Broadcast(event, on: espn, origin: .guide)]), [])
    }

    func test_aChannelNamedAfterTheMatchIsFound_onItsDay() {
        let channels = [channel("US| ESPN+ 12: Tulane vs Wyoming"), channel("US| ESPN+ 13: Tulane vs Army"), channel("US| BASKETBALL: Tulane vs Wyoming")]
        XCTAssertEqual(shown(bowl(on: []), on: channels), ["US| ESPN+ 12: Tulane vs Wyoming"])
        XCTAssertEqual(shown(bowl(on: []), on: channels, at: kickOff.addingTimeInterval(-3 * 86_400)), [])
    }

    func test_americanListingsCallTheirGameFootball() throws {
        let names = try XCTUnwrap(MatchNames(bowl(on: [])))
        XCTAssertTrue(names.appear(in: TeamNames.searchable("Bowl Football: Tulane vs. Wyoming")))
        XCTAssertFalse(names.appear(in: TeamNames.searchable("Basketball: Tulane vs. Wyoming")))
    }

    func test_espnTellsTheBroadcasters_andAnUnknownShapeCostsNothing() throws {
        func networks(_ fields: String) throws -> [String]? {
            let json = """
            {"id": "1", "date": "2026-12-24T20:00Z", "competitions": [{"status": {"type": {"state": "in"}}, \(fields), "competitors": [
              {"homeAway": "home", "team": {"id": "1"}}, {"homeAway": "away", "team": {"id": "2"}}]}]}
            """
            let event = try JSONDecoder().decode(ESPN.Event.self, from: Data(json.utf8))
            return ESPNFeed.events(event, competition: try XCTUnwrap(Competition.with(id: "ncaa-football"))).first?.networks
        }
        XCTAssertEqual(try networks(#""broadcasts": [{"market": "national", "names": ["ESPN"]}], "geoBroadcasts": [{"media": {"shortName": "ESPN"}}, {"media": {"shortName": "ESPN+"}}]"#),
                       ["ESPN", "ESPN+"])
        XCTAssertEqual(try networks(#""broadcasts": "ESPN""#), [])
    }
}
