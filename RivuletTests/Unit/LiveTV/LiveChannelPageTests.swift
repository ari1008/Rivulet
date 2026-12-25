// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// The chips and the list of the Apple TV's Live TV page.
@MainActor
final class LiveChannelPageTests: XCTestCase {
    private func channel(_ id: String, source: String = "a") -> UnifiedChannel {
        UnifiedChannel(id: id, sourceType: .genericM3U, sourceId: source, channelNumber: nil, name: id, callSign: nil,
                       logoURL: nil, streamURL: nil, tvgId: nil, groupTitle: nil, isHD: false)
    }

    private func section(_ scope: LiveTVScope, _ channels: UnifiedChannel...) -> ChannelSection {
        ChannelSection(scope: scope, title: nil, stations: channels.map(Station.init))
    }

    // MARK: Chips

    func test_theOtherScreens_replaceThePagesTheAppleTVDoesNotHave() {
        let chips = LiveChip.all(countries: [], lists: [], current: .mine, hasRecordings: true)
        XCTAssertEqual(chips, [.page(.mine), .sport, .channels, .whatsOn, .guide, .recordings])
    }

    func test_recordings_onlyShowWithASourceThatRecords() {
        XCTAssertFalse(LiveChip.all(countries: [], lists: [], current: .mine, hasRecordings: false).contains(.recordings))
    }

    func test_thePageOnScreen_alwaysHasItsChip() {
        XCTAssertTrue(LiveChip.all(countries: [], lists: [], current: .allChannels, hasRecordings: false).contains(.page(.allChannels)))
    }

    func test_withNoCountry_theFirstPageIsEveryChannel() {
        XCTAssertEqual(LiveChip.firstPage(countries: []), .allChannels)
    }

    // MARK: List

    func test_theFeaturedChannel_isALineOfItsOwnOnTop() {
        let list = LiveChannelList([section(.mine, channel("one"), channel("two"))], featured: channel("two"), sourceId: nil)
        XCTAssertEqual(list.sections.map { $0.channels.map(\.id) }, [["two"], ["one", "two"]])
        XCTAssertNotNil(list.sections[0].title)
    }

    func test_oneSource_keepsItsOwnChannels() {
        let list = LiveChannelList([section(.mine, channel("one"), channel("two", source: "b")), section(.list(id: "l"), channel("three", source: "b"))],
                                   featured: channel("two", source: "b"), sourceId: "a")
        XCTAssertEqual(list.sections.map { $0.channels.map(\.id) }, [["one"]])
    }

    func test_aStationWithSeveralCopies_playsTheOneOfTheSource() {
        let station = Station(id: "tf1", name: "TF1", copies: [channel("b1", source: "b"), channel("a1")], logos: [])
        let list = LiveChannelList([ChannelSection(scope: .allChannels, title: nil, stations: [station])], featured: nil, sourceId: "a")
        XCTAssertEqual(list[IndexPath(item: 0, section: 0)]?.channel.id, "a1")
    }

    func test_focus_comesBackToTheStationInItsSection() {
        let list = LiveChannelList([section(.mine, channel("one"), channel("two"))], featured: channel("two"), sourceId: nil)
        let two = Station(channel("two"))
        XCTAssertEqual(list.indexPath(of: two, in: .mine), IndexPath(item: 1, section: 1))
        XCTAssertEqual(list.indexPath(of: two, in: .allChannels), IndexPath(item: 0, section: 0))
        XCTAssertNil(list.indexPath(of: Station(channel("gone")), in: .mine))
    }

    func test_aLineThatIsNotThere_isNil() {
        XCTAssertNil(LiveChannelList()[IndexPath(item: 0, section: 0)])
        XCTAssertNil(LiveChannelList([section(.mine, channel("one"))], featured: nil, sourceId: nil)[IndexPath(item: 4, section: 0)])
    }
}
