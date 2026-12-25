// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class HomeTopTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    private func greeting(hour: Int, name: String?) -> String {
        DayGreeting.text(name: name, at: Date(timeIntervalSince1970: Double(hour) * 3600), calendar: calendar)
    }

    func test_greetingFollowsTheHour() {
        XCTAssertEqual(greeting(hour: 9, name: "Camille"), "Hello Camille")
        XCTAssertEqual(greeting(hour: 17, name: nil), "Hello")
        XCTAssertEqual(greeting(hour: 18, name: "Camille"), "Good Evening Camille")
        XCTAssertEqual(greeting(hour: 2, name: ""), "Good Evening")
    }

    func test_channelsRowFollowsTheAppUntilTheViewerChooses() {
        let defaults = UserDefaults.standard, key = FavoriteChannelsRow.shownByDefaultKey
        let before = defaults.object(forKey: key)
        defer {
            defaults.set(before, forKey: key)
            FavoriteChannelsRow.reset()
        }
        FavoriteChannelsRow.reset()
        defaults.set(true, forKey: key)
        XCTAssertTrue(FavoriteChannelsRow.isShown)
        FavoriteChannelsRow.setShown(false)
        XCTAssertFalse(FavoriteChannelsRow.isShown)
        FavoriteChannelsRow.reset()
        XCTAssertTrue(FavoriteChannelsRow.isShown)
        defaults.set(false, forKey: key)
        XCTAssertFalse(FavoriteChannelsRow.isShown)
    }

    func test_channelCardsAreTheFavoritesOnly() async {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let channels = ["one", "two", "three"].map {
            UnifiedChannel(id: $0, sourceType: .genericM3U, sourceId: "s", channelNumber: 1, name: $0, groupTitle: "G")
        }
        let epg = Dictionary(uniqueKeysWithValues: channels.map {
            ($0.id, [UnifiedProgram(id: $0.id, channelId: $0.id, title: "On", startTime: now.addingTimeInterval(-60), endTime: now.addingTimeInterval(600))])
        })
        let cards = await FavoriteChannelCards.build(LiveShelves.Input(channels: channels, epg: epg, favoriteIds: ["three", "one"]), now: now)
        XCTAssertEqual(cards.compactMap(\.channel?.id), ["three", "one"])
    }
}
