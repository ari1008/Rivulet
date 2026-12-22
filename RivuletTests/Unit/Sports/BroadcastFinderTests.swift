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

    func test_theNewsNamingBothTeamsIsNotTheMatch() {
        let match = match("ligue-1", "Lyon", "Lens")
        func shown(_ title: String) -> [Broadcast]? {
            let program = UnifiedProgram(id: "p", channelId: "c", title: title, description: "Lyon reçoit Lens ce soir.",
                                         startTime: kickOff, endTime: kickOff.addingTimeInterval(7200))
            let channel = UnifiedChannel(id: "c", sourceType: .genericM3U, sourceId: "s", name: "FR: TF1")
            return BroadcastFinder(channels: [channel], guide: ["c": [program]], during: evening).broadcasts(of: [match])["m"]
        }
        XCTAssertNil(shown("Journal"))
        XCTAssertEqual(shown("Football")?.count, 1)
    }

    func test_channelsInOtherLanguagesAreLeftOut() {
        XCTAssertEqual(channels(for: match("ligue-1", "Lyon", "Lens"), ["DE: SKY SPORT 1": "Lyon - Lens"]), [])
        XCTAssertEqual(channels(for: match("ligue-1", "Lyon", "Lens"), ["BG| DIEMA SPORT 3 4K": "Lyon - Lens"]), [])
    }

    func test_foldingWithAndWithoutAccentsAgree() {
        XCTAssertEqual(TeamNames.folded("  St. Louis: Blues-Wild (HD)!"), "st louis blues wild hd")
        XCTAssertEqual(TeamNames.folded("Bahreïn / Équipe 2"), "bahrein equipe 2")
    }

    func test_phrasesAreWholeWords() {
        let phrases = PhraseSet(["ligue 1", "nba"])
        XCTAssertTrue(phrases.appears(in: TeamNames.searchable("Foot : Ligue 1")))
        XCTAssertTrue(phrases.appears(in: TeamNames.searchable("NBA Live")))
        XCTAssertFalse(phrases.appears(in: TeamNames.searchable("Ligue 10")))
        XCTAssertFalse(phrases.appears(in: TeamNames.searchable("WNBA")))
    }

    @MainActor
    func test_theGuideIsReadAgainOnlyWhenItChanges() async {
        let match = match("ligue-1", "Lyon", "Lens"), channel = UnifiedChannel(id: "c", sourceType: .genericM3U, sourceId: "s", name: "FR: BEIN 1")
        var source = BroadcastGuide.Source(channels: [channel])
        let guide = BroadcastGuide { source }
        func count() async -> Int { await guide.broadcasts(of: [match], now: kickOff)["m"]?.count ?? 0 }
        var shown = await count()
        XCTAssertEqual(shown, 0)
        source.programs = ["c": [UnifiedProgram(id: "p", channelId: "c", title: "Lyon - Lens", startTime: kickOff, endTime: kickOff.addingTimeInterval(7200))]]
        shown = await count()
        XCTAssertEqual(shown, 0, "same version, same reading")
        source.version = 1
        shown = await count()
        XCTAssertEqual(shown, 1)
    }

    func test_aProgrammeThatIsOverGivesWayToOnesStillOn() {
        let event = match("nba", "Cavaliers", "Knicks")
        let over = finder(["Early": "NBA: Cavaliers v Knicks"], at: kickOff.addingTimeInterval(-3600)).broadcasts(of: [event])[event.id] ?? []
        let on = finder(["Late": "NBA: Cavaliers v Knicks"], at: kickOff).broadcasts(of: [event])[event.id] ?? []
        let now = kickOff.addingTimeInterval(5400)
        XCTAssertEqual((over + on).worthWatching(at: now).map(\.channel.name), ["Late"])
        XCTAssertEqual(over.worthWatching(at: now).map(\.channel.name), ["Early"], "a match can outlast its listing")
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
