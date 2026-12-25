// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

final class LiveTVShortcutsTests: XCTestCase {
    private let french = Locale(identifier: "fr_FR")
    private let lists = [ChannelList(id: "l", name: "Kids", channelIds: [])]

    func test_theViewersPageThenNearCountriesThenTheRest() {
        XCTAssertEqual(scopes(.mine).first, .mine)
        XCTAssertEqual(scopes(.mine).dropFirst().first, .country(id: lineup.countries[0].id))
        XCTAssertEqual(Array(scopes(.mine).suffix(3)), [.countries, .whatsOn, .list(id: "l")])
        XCTAssertFalse(scopes(.mine).contains(.country(id: "bg")))
    }

    func test_aPageOpenedFromTheMenuIsNamedToo() {
        let folder = LiveTVScope.folder(ChannelFolder(sourceId: "s", title: "BG| SPORT"))
        XCTAssertEqual(Array(scopes(folder).prefix(2)), [.mine, folder])
        XCTAssertEqual(Set(scopes(.list(id: "l"))).count, scopes(.list(id: "l")).count)
    }

    func test_sportFollowsTheViewersPage() {
        let all = LiveTVShortcuts.all(countries: lineup.countries, lists: lists, current: .allChannels)
        XCTAssertEqual(Array(all.prefix(3)), [.page(.mine), .sport, .page(.allChannels)])
    }

    func test_aCountryPageHoldsItsStations_eachOnce() {
        let id = lineup.countries[0].id
        let sections = LiveTVPage.sections(for: .country(id: id), catalog: ChannelCatalog(channels: channels, sourceNames: []),
                                           favorites: [], lists: [], pins: [], lineup: lineup)
        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(sections.flatMap(\.stations).map(\.name), ["TF1", "France 2"])
        XCTAssertTrue(LiveTVPage.sections(for: .country(id: "zz"), catalog: .empty, favorites: [], lists: [], pins: [], lineup: lineup).isEmpty)
    }

    private var channels: [UnifiedChannel] {
        [("FR| TF1 HD", "FR| GENERAL"), ("FR| TF1 4K", "FR| GENERAL"), ("FR| FRANCE 2 HD", "FR| GENERAL"), ("BG| BNT 1", "BG| BULGARIA")].map {
            UnifiedChannel(id: $0.0, sourceType: .genericM3U, sourceId: "s", name: $0.0, groupTitle: $0.1)
        }
    }

    private var lineup: CountryLineup { CountryLineup(channels: channels, home: ["fr"], locale: french) }

    private func scopes(_ current: LiveTVScope) -> [LiveTVScope] {
        LiveTVShortcuts.scopes(countries: lineup.countries, lists: lists, current: current, homeCountries: ["fr"])
    }
}
