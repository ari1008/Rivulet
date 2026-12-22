// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class AlertsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let show = LikedTitle(kind: .show, title: "Severance", imdbId: "tt1")

    // MARK: Sport

    func test_onlyFrenchAndEnglishChannelsMakeAnAlert() {
        let match = match("a", startsIn: 3600)
        func alerts(_ languages: [BroadcastLanguage?]) -> [PlannedAlert] {
            SportAlerts.alerts(for: [match], broadcasts: ["a": languages.enumerated().map { broadcast("C\($0)", $1) }], teamIds: [], now: now)
        }
        XCTAssertEqual(alerts([.french]).map(\.date), [now.addingTimeInterval(3000)])
        XCTAssertTrue(alerts([.french, .english])[0].body.contains("C0"))
        XCTAssertTrue(alerts([.french, .english])[0].body.contains("C1"))
        XCTAssertEqual(alerts([.other, nil]), [])
        XCTAssertEqual(alerts([]), [])
    }

    func test_followedTeamsWinWhenThereAreTooMany() {
        let league = (0..<SportAlerts.limit).map { match("l\($0)", startsIn: 3600) }
        let mine = match("mine", startsIn: 7200)
        let events = league + [mine]
        let shown = Dictionary(uniqueKeysWithValues: events.map { ($0.id, [broadcast("C", .french)]) })
        let alerts = SportAlerts.alerts(for: events, broadcasts: shown, teamIds: ["mine1"], now: now)
        XCTAssertEqual(alerts.count, SportAlerts.limit)
        XCTAssertEqual(alerts.first?.id, "mine")
    }

    // MARK: Releases

    func test_aTitleJustLikedBringsNoNews_aNewSeasonDoes() async {
        let source = Source(), watch = ReleaseWatch(source: source, defaults: defaults(), now: now)
        await source.set([release(2, nil)])
        var news = await watch.check([show], now: now)
        XCTAssertEqual(news, [])
        XCTAssertEqual(watch.coming.map(\.id), ["tt1/season/2"])
        await source.set([release(3, nil)])
        news = await watch.check([show], now: now)
        XCTAssertEqual(news.map(\.id), ["tt1/season/3"])
        news = await watch.check([show], now: now)
        XCTAssertEqual(news, [], "told once")
    }

    func test_aDateIsNews_andGetsAnAlertOnTheDay() async {
        let source = Source(), watch = ReleaseWatch(source: source, defaults: defaults(), now: now)
        await source.set([release(3, nil)])
        _ = await watch.check([show], now: now)
        await source.set([release(3, now.addingTimeInterval(30 * 86_400))])
        let news = await watch.check([show], now: now)
        XCTAssertEqual(news.count, 1)
        XCTAssertEqual(watch.releaseDayAlerts(now: now).map(\.id), ["tt1/season/3/day"])
    }

    func test_aSourceThatFailsForgetsNothing() async {
        let source = Source(), watch = ReleaseWatch(source: source, defaults: defaults(), now: now)
        await source.set([release(3, nil)])
        _ = await watch.check([show], now: now)
        await source.set(nil)
        _ = await watch.check([show], now: now)
        await source.set([release(3, nil)])
        let news = await watch.check([show], now: now)
        XCTAssertEqual(news, [])
    }

    func test_readingTheSources() throws {
        let seasons = try JSONDecoder().decode([PublicReleaseSource.Season].self, from: Data("""
        [{"number": 1, "premiereDate": "2022-02-18"}, {"number": 2, "premiereDate": null}]
        """.utf8))
        XCTAssertEqual(PublicReleaseSource.releases(seasons, of: show).map(\.id), ["tt1/season/2"])
        XCTAssertEqual(PublicReleaseSource.releases(Array(seasons.prefix(1)), of: show), [])

        let answer = try JSONDecoder().decode(PublicReleaseSource.Answer.self, from: Data("""
        {"results": {"bindings": [
          {"next": {"value": "http://www.wikidata.org/entity/Q1"}, "nextLabel": {"value": "Dune 2"}, "date": {"value": "2024-02-27T00:00:00Z"}},
          {"next": {"value": "http://www.wikidata.org/entity/Q2"}, "nextLabel": {"value": "Q2"}}]}}
        """.utf8))
        let sequels = PublicReleaseSource.releases(answer, of: LikedTitle(kind: .movie, title: "Dune", imdbId: "tt2"))
        XCTAssertEqual(sequels.map(\.title), ["Dune 2"])
        XCTAssertNotNil(sequels[0].date)
    }

    // MARK: Helpers

    private actor Source: ReleaseSource {
        private var answer: [Release]? = []
        func set(_ answer: [Release]?) { self.answer = answer }
        func releases(following title: LikedTitle) async throws -> [Release] {
            guard let answer else { throw URLError(.timedOut) }
            return answer
        }
    }

    private func defaults() -> UserDefaults { UserDefaults(suiteName: UUID().uuidString)! }
    private func release(_ season: Int, _ date: Date?) -> Release {
        Release(id: "tt1/season/\(season)", title: "S\(season)", likedTitle: "Severance", date: date)
    }

    private func match(_ id: String, startsIn delay: TimeInterval) -> SportEvent {
        let sides = ["\(id)1", "\(id)2"].map {
            SportEvent.Side(team: SportTeam(id: $0, competitionId: "ligue-1", name: $0, shortName: $0, logo: nil, color: nil))
        }
        return SportEvent(id: id, competitionId: "ligue-1", title: nil, stage: nil, start: now.addingTimeInterval(delay),
                          state: .scheduled, clock: nil, sides: sides, isRace: false)
    }

    private func broadcast(_ name: String, _ language: BroadcastLanguage?) -> Broadcast {
        Broadcast(channel: UnifiedChannel(id: name, sourceType: .genericM3U, sourceId: "s", name: name),
                  program: UnifiedProgram(id: name, channelId: name, title: "", startTime: now, endTime: now), language: language)
    }
}
