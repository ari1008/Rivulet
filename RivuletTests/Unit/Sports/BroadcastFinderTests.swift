// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class BroadcastFinderTests: XCTestCase {
    private let kickOff = Date(timeIntervalSince1970: 1_800_000_000)
    private var evening: DateInterval { DateInterval(start: kickOff.addingTimeInterval(-7200), duration: 6 * 3600) }

    func test_frenchTitlesNameTheMatch() {
        let match = match("ligue-1", "Paris Saint-Germain", "Marseille")
        XCTAssertEqual(channels(for: match, ["FR: CANAL+ FHD": "Football : PSG - OM"]), ["FR: CANAL+ FHD"])
        XCTAssertEqual(channels(for: match, ["FR: CANAL+ FHD": "Football : Paris-SG / Marseille"]), ["FR: CANAL+ FHD"])
        XCTAssertEqual(channels(for: match, ["FR: CANAL+ FHD": "Football : PSG - Lens"]), [])
    }

    func test_anotherSportOfTheSameClubsIsNotTheMatch() {
        let football = match("ligue-1", "Paris Saint-Germain", "Nantes"), handball = match("starligue", "Paris Saint-Germain Handball", "HBC Nantes")
        let guide = ["FR: BEIN 1": "Handball : PSG - Nantes"]
        XCTAssertEqual(channels(for: football, guide), [])
        XCTAssertEqual(channels(for: handball, guide), ["FR: BEIN 1"])
    }

    func test_shortNamesAreWholeWords() {
        // "ol" is Lyon, but not inside "Football".
        XCTAssertEqual(channels(for: match("ligue-1", "Lyon", "Lens"), ["FR: BEIN 1": "Football : Lens - Brest"]), [])
    }

    func test_replaysAndOtherHoursAreLeftOut() {
        let match = match("ligue-1", "Lyon", "Lens")
        XCTAssertEqual(channels(for: match, ["FR: BEIN 1": "Football : Lyon - Lens (Rediffusion)"]), [])
        XCTAssertEqual(channels(for: match, ["FR: BEIN 1": "Football : Lyon - Lens"], at: kickOff.addingTimeInterval(3 * 3600)), [])
    }

    func test_frenchComesFirst_andOneStationCountsOnce() {
        let shown = channels(for: match("ligue-1", "Lyon", "Lens"), [
            "UK: TNT SPORTS 1": "Lyon v Lens", "FR: BEIN 1 HD": "Football : Lyon - Lens", "FR: BEIN 1 4K": "Football : Lyon - Lens",
        ])
        XCTAssertEqual(shown, ["FR: BEIN 1 4K", "UK: TNT SPORTS 1"])
    }

    func test_aRaceIsFoundByItsCompetition() {
        let race = SportEvent(id: "r", competitionId: "formula-1", title: "Bahrain GP", stage: "Race", start: kickOff,
                              state: .scheduled, clock: nil, sides: [], isRace: true)
        XCTAssertEqual(channels(for: race, ["FR: CANAL+ SPORT": "Formule 1 : Grand Prix de Bahreïn", "FR: M6": "Turbo"]), ["FR: CANAL+ SPORT"])
    }

    func test_enduroComesFromTheGuideAlone() throws {
        let finder = finder(["FR: AUTOMOTO": "Enduro : Championnat du monde"], at: kickOff)
        let events = finder.airings(of: try XCTUnwrap(Competition.with(id: "enduro")))
        XCTAssertEqual(events.map(\.title), ["Enduro : Championnat du monde"])
        XCTAssertEqual(finder.broadcasts(of: events)[events[0].id]?.map(\.channel.name), ["FR: AUTOMOTO"])
    }

    // MARK: Helpers

    private func match(_ competition: String, _ home: String, _ away: String) -> SportEvent {
        let sides = [home, away].map {
            SportEvent.Side(team: SportTeam(id: $0, competitionId: competition, name: $0, shortName: $0, logo: nil, color: nil))
        }
        return SportEvent(id: "m", competitionId: competition, title: nil, stage: nil, start: kickOff, state: .scheduled,
                          clock: nil, sides: sides, isRace: false)
    }

    private func finder(_ titles: [String: String], at start: Date) -> BroadcastFinder {
        let channels = titles.keys.map { UnifiedChannel(id: $0, sourceType: .genericM3U, sourceId: "s", name: $0) }
        let guide = titles.mapValues { title in
            [UnifiedProgram(id: title, channelId: "", title: title, startTime: start.addingTimeInterval(-600), endTime: start.addingTimeInterval(7200))]
        }
        return BroadcastFinder(channels: channels, guide: guide, during: evening)
    }

    private func channels(for event: SportEvent, _ titles: [String: String], at start: Date? = nil) -> [String] {
        finder(titles, at: start ?? kickOff).broadcasts(of: [event])[event.id]?.map(\.channel.name) ?? []
    }
}
