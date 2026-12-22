// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class CountryLineupTests: XCTestCase {
    private let french = Locale(identifier: "fr_FR")

    func test_frenchChannelsFollowTheirNumbers_thenTheProvidersOrder() {
        let lineup = lineup(["RTL9 HD", "M6 HD", "FRANCE 2 HD", "CANAL+ HD", "SYFY", "TF1 HD", "FRANCE 3"], in: "FR| FRANCE HD")
        XCTAssertEqual(lineup.countries.first?.stations.map(\.name),
                       ["TF1", "France 2", "France 3", "Canal+", "M6", "RTL9", "SYFY"])
    }

    func test_americanNetworksComeFirst_withTheirNewYorkStations() {
        let names = ["CNN HD", "ESPN 2 HD", "ABC 9 SYRACUSE NY (WSYR)", "NBC 4 NEW YORK NY (WNBC)", "ESPN HD", "ABC HD", "ABC 7 NEW YORK NY (WABC)"]
        let stations = CountryLineup(channels: names.map { channel("US| \($0)", "US| ENTERTAINMENT") }, locale: french).countries[0].stations
        XCTAssertEqual(stations.map(\.name), ["ABC", "NBC", "ESPN", "ESPN2", "CNN", "ABC 9 SYRACUSE NY (WSYR)"])
        XCTAssertEqual(stations[0].copies.count, 2)
    }

    func test_copiesOfAStationAreOneLine_bestPictureFirst() {
        let stations = lineup(["TF1 HD ᴿᴬᵂ", "TF1 4K", "TF1 LQ", "TF1 SERIES 4K", "TF1 SÉRIES FILMS FHD"], in: "FR| FRANCE").countries[0].stations
        XCTAssertEqual(stations.map(\.name), ["TF1", "TF1 Séries Films"])
        XCTAssertEqual(stations[0].copies.map(\.name), ["FR| TF1 4K", "FR| TF1 HD ᴿᴬᵂ", "FR| TF1 LQ"])
    }

    func test_theFolderTellsTheCountry() {
        XCTAssertEqual(ChannelName.country(ofFolder: "FR| SPORTS HD"), "fr")
        XCTAssertEqual(ChannelName.country(ofFolder: "SK| SOUTH KOREA"), "kr")
        XCTAssertEqual(ChannelName.country(ofFolder: "CH| SWITZERLAND"), "ch")
        XCTAssertEqual(ChannelName.country(ofFolder: "CH| CHINA / HONGKONG"), "cn")
        XCTAssertEqual(ChannelName.country(ofFolder: "NZ| NEW ZEALAND"), "nz")
        XCTAssertEqual(ChannelName.country(ofFolder: "LAT| ARGENTINA"), "ar")
        XCTAssertNil(ChannelName.country(ofFolder: "4K UHD 3840P"))
        XCTAssertNil(ChannelName.country(ofFolder: ""))
    }

    func test_homeComesFirst_thenThePopular_thenByName_andTheUnknownLast() {
        let channels = [channel("4K RELAX", "4K RELAX"), channel("UK| BBC 1", "UK| GENERAL"), channel("DE| ZDF", "DE| ALLGEMEIN"),
                        channel("US| CNN", "US| NEWS NETWORK"),
                        channel("FR| TF1", "FR| FRANCE HD")]
        XCTAssertEqual(CountryLineup(channels: channels, home: ["fr"], locale: french).countries.map(\.code), ["fr", "gb", "us", "de", nil])
        XCTAssertEqual(CountryLineup.homeCountries(Locale(identifier: "fr_BE")), ["be", "fr"])
    }

    func test_eventsRerunsAndHeadingsAreNoStations() {
        let channels = [channel("FR| SOCCER 01", "FR| SOCCER PPV"), channel("FR| FRIENDS 24/7", "FR| SERIES"),
                        channel("FR| ##### FRANCE #####", "FR| FRANCE HD")]
        XCTAssertTrue(CountryLineup(channels: channels, locale: french).countries.isEmpty)
    }

    func test_aTitleLosesItsMarksAndNothingElse() {
        XCTAssertEqual(ChannelName.title(of: "FR| CANAL+ SPORT 360 FHD ᴿᴬᵂ"), "CANAL+ SPORT 360")
        XCTAssertEqual(ChannelName.title(of: "SW| BLUE SPORT 1 HD"), "BLUE SPORT 1")
        XCTAssertEqual(ChannelName.title(of: "M6 Full HD"), "M6")
        XCTAssertEqual(ChannelName.title(of: "MARVEL: THOR FHD"), "MARVEL: THOR")
        XCTAssertEqual(ChannelName.title(of: "4K"), "4K")
        XCTAssertEqual(ChannelName.title(of: "4K| FRANCE 2 FR"), "FRANCE 2 FR")
    }

    func test_aPictureSeveralStationsShareComesAfterAStationsOwnLogo() {
        let shared = URL(string: "https://logos.test/4k.png")!, own = URL(string: "https://logos.test/tf1.png")!
        let channels = [channel("FR| TF1 4K", "FR| FRANCE 4K", logo: shared), channel("FR| M6 4K", "FR| FRANCE 4K", logo: shared),
                        channel("FR| TF1 HD", "FR| FRANCE HD", logo: own)]
        XCTAssertEqual(CountryLineup(channels: channels, locale: french).countries[0].stations.map(\.logos), [[own, shared], [shared]])
    }

    func test_eachLogoOnce() {
        let url = URL(string: "https://logos.test/tf1.png")!
        let copies = ["TF1 HD", "TF1 4K", "TF1 SD"].map { channel("FR| \($0)", "FR| FRANCE", logo: $0 == "TF1 SD" ? nil : url) }
        XCTAssertEqual(CountryLineup(channels: copies, locale: french).countries.first?.stations.first?.logos, [url])
    }

    private func lineup(_ names: [String], in folder: String) -> CountryLineup {
        CountryLineup(channels: names.map { channel("FR| \($0)", folder) }, home: ["fr"], locale: french)
    }

    private func channel(_ name: String, _ folder: String, logo: URL? = nil) -> UnifiedChannel {
        UnifiedChannel(id: name, sourceType: .xtream, sourceId: "s", name: name, logoURL: logo, groupTitle: folder)
    }
}
