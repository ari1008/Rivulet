// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class TonightPlanTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func event(_ id: String, _ state: SportEvent.State, _ start: Date) -> SportEvent {
        SportEvent(id: id, competitionId: "ligue-1", title: id, stage: nil, start: start, state: state, clock: nil, sides: [], isRace: false)
    }

    private func item(_ id: String, _ kind: MediaKind = .movie, show: String? = nil, minutes: Double? = nil, played: Bool = false,
                      offset: Double = 0) -> MediaItem {
        MediaItem(ref: MediaItemRef(providerID: "p", itemID: id), kind: kind, title: id, sortTitle: nil, overview: nil, year: nil,
                  runtime: minutes.map { $0 * 60 }, parentRef: nil, grandparentRef: show.map { MediaItemRef(providerID: "p", itemID: $0) },
                  episodeNumber: nil, seasonNumber: nil, childProgress: nil,
                  userState: MediaUserState(isPlayed: played, viewOffset: offset * 60, isFavorite: false, lastViewedAt: nil),
                  artwork: MediaArtwork(poster: nil, backdrop: nil, thumbnail: nil, logo: nil), parentArtwork: nil, grandparentArtwork: nil)
    }

    func test_theEveningRunsPastMidnight() {
        let evening = DateInterval(start: date(22, 17), end: date(23, 5))
        for now in [date(22, 9), date(22, 21), date(23, 1)] {
            XCTAssertEqual(TonightPlan.evening(of: now, calendar: calendar), evening)
        }
    }

    func test_myTeamsComeFirstAndTheAfternoonIsLeftOut() {
        let evening = TonightPlan.evening(of: date(22, 20), calendar: calendar)
        let events = [event("live", .live, date(22, 16)), event("late", .scheduled, date(22, 23)), event("mine", .scheduled, date(22, 21)),
                      event("noon", .finished, date(22, 12)), event("off", .postponed, date(22, 21)), event("tomorrow", .scheduled, date(23, 21))]
        XCTAssertEqual(TonightPlan.matches(events, in: evening) { $0.id == "mine" }.map(\.id), ["mine", "live", "late"])
    }

    func test_aFollowedClubsCupsAreSearched() {
        let club = SportTeam(id: "1", competitionId: "ligue-1", name: "A", shortName: "A", logo: nil, color: nil)
        let found = Set(TonightPlan.competitions(teams: [club], followed: [Competition.with(id: "nba")!]).map(\.id))
        XCTAssertTrue(found.isSuperset(of: ["ligue-1", "champions-league", "nba"]))
        XCTAssertFalse(found.contains("euroleague"))
        XCTAssertTrue(TonightPlan.competitions(teams: [], followed: []).isEmpty)
    }

    func test_oneEpisodePerShow() {
        let items = [item("m"), item("a1", .episode, show: "a"), item("a2", .episode, show: "a"), item("b1", .episode, show: "b")]
        XCTAssertEqual(TonightPlan.episodes(items).map(\.title), ["a1", "b1"])
    }

    func test_moviesKeepTheirOrderAllEveningAndTheWatchlistLeads() {
        let others = (0..<20).map { item("o\($0)") }
        func order(_ day: Int) -> [String] {
            TonightPlan.movies(watchlist: [item("w"), item("seen", played: true)], others: others + [item("w"), item("e", .episode)],
                               evening: TonightPlan.evening(of: date(day, 20), calendar: calendar)).map(\.title)
        }
        XCTAssertEqual(order(22), order(22))
        XCTAssertNotEqual(order(22), order(23))
        XCTAssertEqual(order(22).first, "w")
        XCTAssertEqual(order(22).count, 21)
    }

    func test_aMovieThatFitsBeforeTheMatch() {
        let now = date(22, 19), matches = [event("m", .scheduled, date(22, 21)), event("n", .scheduled, date(22, 22))]
        func after(_ movie: MediaItem) -> String? {
            TonightPlan.end(of: movie, from: now).flatMap { TonightPlan.matchAfter($0, now: now, matches: matches)?.id }
        }
        XCTAssertEqual(after(item("short", minutes: 100)), "m")
        XCTAssertNil(after(item("long", minutes: 150)))
        XCTAssertEqual(after(item("started", minutes: 150, offset: 60)), "m")
        XCTAssertNil(TonightPlan.end(of: item("unknown"), from: now))
    }
}
