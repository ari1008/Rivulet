// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

/// The names French IPTV playlists use, against a guide that names stations plainly.
final class GuideMatcherTests: XCTestCase {
    private func result(channels: [(id: String, name: String)], listed: Set<String>) -> XMLTVParser.ParseResult {
        let start = Date(timeIntervalSince1970: 0)
        let programme = { (id: String) in
            XMLTVParser.ParsedProgram(channelId: id, start: start, stop: start.addingTimeInterval(3600), title: id,
                                      subtitle: nil, description: nil, category: nil, icon: nil, posterIcon: nil,
                                      landscapeIcon: nil, episodeNum: nil, isNew: false)
        }
        return XMLTVParser.ParseResult(
            channels: Dictionary(uniqueKeysWithValues: channels.map {
                ($0.id, XMLTVParser.ParsedXMLTVChannel(id: $0.id, displayName: $0.name, iconURL: nil))
            }),
            programs: Dictionary(uniqueKeysWithValues: listed.map { ($0, [programme($0)]) }))
    }

    func test_decoratedNameFindsThePlainStation() {
        let guide = result(channels: [("TF1.fr", "TF1"), ("CanalPlusSport.fr", "Canal+ Sport")],
                           listed: ["TF1.fr", "CanalPlusSport.fr"])
        XCTAssertEqual(guide.guideIds(for: ["a": ["FR: TF1 FHD"], "b": ["unknown.id", "|FR| CANAL+ SPORT 4K"]]),
                       ["a": "TF1.fr", "b": "CanalPlusSport.fr"])
    }

    /// The reported bug: the playlist's id exists in the guide but has no listings.
    func test_anIdWithoutListingsGivesWayToOneWithThem() {
        let guide = result(channels: [("tf1hd", "TF1 HD"), ("TF1.fr", "TF1")], listed: ["TF1.fr"])
        XCTAssertEqual(guide.guideIds(for: ["a": ["tf1hd", "FR: TF1 HD"]]), ["a": "TF1.fr"])
    }

    func test_theIdNamesTheStationToo() {
        let guide = result(channels: [("LEquipe21.fr", "La chaine l’Équipe")], listed: ["LEquipe21.fr"])
        XCTAssertEqual(guide.guideIds(for: ["a": ["FR: L'EQUIPE 21 HD"]]), ["a": "LEquipe21.fr"])
    }

    func test_anotherCountrysStationNeverMatches() {
        let guide = result(channels: [("Eurosport1.fr", "Eurosport 1")], listed: ["Eurosport1.fr"])
        XCTAssertEqual(guide.guideIds(for: ["uk": ["UK: Eurosport 1 HD"]]), [:])
        XCTAssertEqual(guide.guideIds(for: ["fr": ["FR: Eurosport 1 HD"]]), ["fr": "Eurosport1.fr"])
    }

    func test_theSameCountryWinsAndNoCountryDoesNotGuess() {
        let guide = result(channels: [("Arte.be", "Arte TV"), ("Arte.fr", "Arte TV")], listed: ["Arte.be", "Arte.fr"])
        XCTAssertEqual(guide.guideIds(for: ["fr": ["FR: ARTE TV HD"]]), ["fr": "Arte.fr"])
        XCTAssertEqual(guide.guideIds(for: ["none": ["ARTE TV HD"]]), [:])
    }

    func test_theFilterKeepsEveryPossibleMatch() {
        let channels = result(channels: [("tf1hd", "TF1 HD"), ("TF1.fr", "TF1"), ("M6.fr", "M6")], listed: []).channels
        let keeps = XMLTVParser.GuideFilter(candidates: ["a": ["tf1hd", "FR: TF1 HD"]], notBefore: .distantPast)
            .keeps(channels: channels)
        XCTAssertTrue(keeps("tf1hd"))
        XCTAssertTrue(keeps("TF1.fr"))
        XCTAssertFalse(keeps("M6.fr"))
    }
}
