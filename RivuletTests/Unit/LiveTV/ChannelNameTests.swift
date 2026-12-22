// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class ChannelNameTests: XCTestCase {
    func test_oneStationUnderManyNames() {
        for raw in ["TF1", "FR: TF1 FHD", "|FR| TF1 HD", "[FR] TF1 4K", "FR - TF1 HEVC", "FR| TF1 ᴴᴰ", "TF1 HD FR", "TF1 FR HD"] {
            XCTAssertEqual(ChannelName(raw).station, "tf1", raw)
        }
    }

    func test_readsCountryAndQuality() {
        let name = ChannelName("FR: beIN SPORTS 1 FHD HEVC")
        XCTAssertEqual(name.station, "beinsport1")
        XCTAssertEqual(name.country, "fr")
        XCTAssertEqual(name.quality, .fullHD)
        XCTAssertEqual(ChannelName("UK: Sky Sports F1 UHD").country, "gb")
        XCTAssertNil(ChannelName("Arte").quality)
        XCTAssertNil(ChannelName("Arte").country)
    }

    func test_spelledOutQualities() {
        XCTAssertEqual(ChannelName("M6 Full HD").quality, .fullHD)
        XCTAssertEqual(ChannelName("M6 1080p 50 FPS").station, "m6")
        XCTAssertEqual(ChannelName("M6 H.265").station, "m6")
    }

    func test_plusTellsStationsApart() {
        XCTAssertNotEqual(ChannelName("TF1 +1").station, ChannelName("TF1").station)
        XCTAssertNotEqual(ChannelName("Ligue 1+").station, ChannelName("Ligue 1").station)
        XCTAssertEqual(ChannelName("CANAL PLUS SPORT").station, ChannelName("Canal+ Sport").station)
    }

    func test_accentsAndPunctuationDoNotMatter() {
        XCTAssertEqual(ChannelName("FR: 13EME RUE").station, ChannelName("13ème rue").station)
        XCTAssertEqual(ChannelName("RMC Découverte").station, ChannelName("RMC DECOUVERTE").station)
    }

    func test_knownAliasesMeet() {
        XCTAssertEqual(ChannelName("FR: L'EQUIPE HD").station, ChannelName("La chaine l’Équipe").station)
        XCTAssertEqual(ChannelName("SCIENCE & VIE TV").station, ChannelName("Science et Vie TV").station)
    }

    /// A code is a country only with a mark after it, and the first word is always the station's.
    func test_namesThatLookLikeCodesStayWhole() {
        XCTAssertEqual(ChannelName("France 2").station, "france2")
        XCTAssertNil(ChannelName("France 2").country)
        XCTAssertEqual(ChannelName("HD1").station, "hd1")
        XCTAssertEqual(ChannelName("4K").station, "4k")
        XCTAssertEqual(ChannelName("M6 | HD").station, "m6")
    }

    func test_aThemeInPlaceOfTheCountryTakesTheFoldersCountry() {
        XCTAssertEqual(ChannelName.resolvingLabel("ENF| GULLI HD", folder: "FR| ENFANTS HD"), "fr| GULLI HD")
        XCTAssertEqual(ChannelName.resolvingLabel("PRIME| 13EME RUE", folder: "FR| PRIME ᴿᴬᵂ"), "fr| 13EME RUE")
        // Another country's channel in a French folder stays its own, and a folder without a country tells nothing.
        XCTAssertEqual(ChannelName.resolvingLabel("AF| CANAL+ SPORT", folder: "FR| SPORT"), "AF| CANAL+ SPORT")
        XCTAssertEqual(ChannelName.resolvingLabel("SP| GOLF+", folder: "Golf"), "SP| GOLF+")
    }

    func test_lowQualityIsNotPartOfTheStation() {
        XCTAssertEqual(ChannelName("FR| M6 LQ").station, "m6")
    }

    func test_countryOfAGuideId() {
        XCTAssertEqual(ChannelName.country(ofGuideId: "TF1.fr"), "fr")
        XCTAssertEqual(ChannelName.country(ofGuideId: "Sky.uk"), "gb")
        XCTAssertNil(ChannelName.country(ofGuideId: "tf1"))
    }
}
