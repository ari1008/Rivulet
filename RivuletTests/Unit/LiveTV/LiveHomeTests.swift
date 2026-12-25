// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

final class LiveHomeTests: XCTestCase {
    /// 6 pm in Paris.
    private let now = Date(timeIntervalSince1970: 1_800_032_400)
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }

    // MARK: Featured programme

    func test_theChannelWatchedLastComesBeforeTheFavorites() {
        let home = home(["a", "b", "c"], on: ["a", "b", "c"], favorites: ["a"], recent: ["c", "b"])
        XCTAssertEqual(home.featured?.channel.id, "c")
        XCTAssertEqual(home.featured?.title, "On c")
    }

    func test_aFollowedMatchComesBeforeTheChannelWatchedLast() {
        let match = LiveMatch(event: match("Lyon – Lens"), channel: channel("b"))
        let home = home(["a", "b"], on: ["a", "b"], recent: ["a"], match: match)
        XCTAssertEqual(home.featured?.channel.id, "b")
        XCTAssertEqual(home.featured?.title, "Lyon – Lens")
    }

    func test_aChannelWithSomethingOnComesBeforeOneWithoutAGuide() {
        XCTAssertEqual(home(["a", "b"], on: ["b"], favorites: ["b"], recent: ["a"]).featured?.channel.id, "b")
    }

    func test_withoutAGuideTheChannelShowsAlone() {
        let featured = home(["a", "b"], favorites: ["b"]).featured
        XCTAssertEqual(featured?.channel.id, "b")
        XCTAssertNil(featured?.program)
        XCTAssertEqual(featured?.title, "b")
    }

    func test_withNoFavoriteAndNothingWatchedThereIsNone() {
        let home = home(["a", "b"], on: ["a"])
        XCTAssertNil(home.featured)
        XCTAssertTrue(home.rows.isEmpty)
    }

    func test_lockedAndAdultChannelsAreNeverPutForward() {
        let locked = channel("locked", group: "FR| Privé"), marked = channel("marked", isAdult: true), named = channel("named", group: "XXX | ADULTS")
        var input = input([locked, marked, named, channel("fine")], on: ["locked", "marked", "named", "fine"])
        input.favoriteIds = ["locked", "marked", "named", "fine"]
        input.recentChannelIds = ["marked", "locked", "named"]
        input.lockedFolders = [locked.folder!]
        input.match = LiveMatch(event: match("Final"), channel: locked)
        XCTAssertEqual(LiveHome(input, now: now, calendar: calendar).featured?.channel.id, "fine")
    }

    // MARK: Rows

    func test_theFavoritesThenThePinnedLists() {
        var input = input(["a", "b", "c"].map { channel($0) }, on: ["a"])
        input.favoriteIds = ["b", "a"]
        input.lists = [ChannelList(id: "l", name: "Mine", channelIds: ["c"])]
        input.pins = [.list(id: "l")]
        let rows = LiveHome(input, now: now, calendar: calendar).rows
        XCTAssertEqual(rows.map(\.kind), [.channels(.mine), .channels(.list(id: "l"))])
        XCTAssertEqual(rows.map { $0.items.compactMap(\.channel?.id) }, [["b", "a"], ["c"]])
    }

    func test_aRowHoldsNoMoreThanItsLimit() {
        let ids = (0..<200).map { "c\($0)" }
        XCTAssertEqual(home(ids, favorites: ids).rows.first?.items.count, LiveHome.rowLimit)
    }

    func test_liveSportPutsFavoritesFirst_andLeavesOutTheRest() {
        let channels = ["us", "fr", "fav"].map { channel($0, name: $0 == "fr" ? "FR| Sport Un" : "US| Sport \($0)") } + [channel("film")]
        var input = input(channels, on: [])
        for id in ["us", "fr", "fav"] { input.epg[id] = [program(id, -600, 3600, category: "Sports")] }
        input.epg["film"] = [program("film", -600, 3600, category: "Movie")]
        input.favoriteIds = ["fav"]
        let sport = LiveHome(input, now: now, calendar: calendar).rows.first { $0.kind == .sport }
        XCTAssertEqual(sport?.items.compactMap(\.channel?.id), ["fav", "fr", "us"])
    }

    func test_oneCopyOfEachStationInLiveSport() {
        let copies = [channel("sd", name: "FR| Sport Un SD"), channel("hd", name: "FR| Sport Un HD")]
        var input = input(copies, on: [])
        for copy in copies { input.epg[copy.id] = [program(copy.id, -600, 3600, category: "Sports")] }
        XCTAssertEqual(LiveHome(input, now: now, calendar: calendar).rows.first { $0.kind == .sport }?.items.count, 1)
    }

    func test_tonightIsTheLongestProgrammeOfPrimeTime() {
        // From 6 pm: at 8:20, 8:50, 9:10 and 11:30 pm.
        let guide = [program("a", 8400, 10200), program("a", 10200, 11400), program("a", 11400, 18000), program("a", 19800, 30000)]
        let found = TonightOnTV.programmes(on: [channel("a")], epg: ["a": guide], now: now, calendar: calendar)
        XCTAssertEqual(found.map(\.program.startTime), [now.addingTimeInterval(11400)])
    }

    func test_thePageExpiresWhenTheFirstProgrammeEnds() {
        var input = input([channel("a"), channel("b")], on: [])
        input.epg = ["a": [program("a", -600, 900)], "b": [program("b", -600, 300)]]
        input.favoriteIds = ["a", "b"]
        XCTAssertEqual(LiveHome(input, now: now, calendar: calendar).expires, now.addingTimeInterval(300))
    }

    func test_aWholeProvidersLineupIsReadQuickly() {
        let channels = (0..<53_000).map { channel("c\($0)", name: "FR| Station \($0) HD", group: "FR| Group \($0 / 200)") }
        var input = input(channels, on: Set((0..<53_000).lazy.filter { $0 % 2 == 0 }.map { "c\($0)" }))
        input.favoriteIds = ["c2", "c4"]
        for id in input.epg.keys { input.epg[id] = [program(id, -600, 3600, category: "Sports")] }
        let start = ContinuousClock.now
        XCTAssertEqual(LiveHome(input, now: now, calendar: calendar).featured?.channel.id, "c2")
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(2))
    }

    // MARK: Helpers

    private func home(_ ids: [String], on: Set<String> = [], favorites: [String] = [], recent: [String] = [], match: LiveMatch? = nil) -> LiveHome {
        var input = input(ids.map { channel($0) }, on: on)
        input.favoriteIds = favorites
        input.recentChannelIds = recent
        input.match = match
        return LiveHome(input, now: now, calendar: calendar)
    }

    private func input(_ channels: [UnifiedChannel], on: Set<String>) -> LiveHome.Input {
        LiveHome.Input(catalog: ChannelCatalog(channels: channels, sourceNames: [(id: "s", name: "Source")]),
                       epg: Dictionary(uniqueKeysWithValues: on.map { ($0, [program($0, -600, 3600)]) }))
    }

    private func channel(_ id: String, name: String? = nil, group: String = "General", isAdult: Bool? = nil) -> UnifiedChannel {
        UnifiedChannel(id: id, sourceType: .genericM3U, sourceId: "s", name: name ?? id, groupTitle: group, isAdult: isAdult)
    }

    private func program(_ id: String, _ from: TimeInterval, _ to: TimeInterval, category: String? = nil) -> UnifiedProgram {
        UnifiedProgram(id: "\(id):\(from)", channelId: id, title: "On \(id)", startTime: now.addingTimeInterval(from),
                       endTime: now.addingTimeInterval(to), category: category)
    }

    private func match(_ title: String) -> SportEvent {
        SportEvent(id: "e", competitionId: "c", title: title, stage: nil, start: now, state: .live, clock: nil, sides: [], isRace: false)
    }
}
