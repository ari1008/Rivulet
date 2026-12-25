// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class StationGuideTests: XCTestCase {
    private let noon = Date(timeIntervalSince1970: 1_705_320_000)  // 2024-01-15 12:00 UTC

    private func guide() async throws -> StationGuide {
        let xml = """
        <tv><channel id="TF1.fr"><display-name>TF1</display-name></channel>
        <channel id="off.fr"><display-name>Off</display-name></channel>
        <programme start="20240115120000 +0000" stop="20240115130000 +0000" channel="TF1.fr"><title>Journal</title><icon src="http://pics.invalid/1.jpg"/></programme>
        <programme start="20240116120000 +0000" stop="20240116130000 +0000" channel="TF1.fr"><title>Demain</title></programme></tv>
        """
        let result = try await XMLTVParser().parse(data: Data(xml.utf8))
        return StationGuide(result, candidates: ["hd": ["TF1.fr"], "4k": ["TF1.fr"], "off": ["off.fr"], "other": ["M6.fr"]])
    }

    func test_everyChannelOfAStationShowsItUnderItsOwnId() async throws {
        let listings = try await guide().listings(for: ["hd", "4k", "off", "other"], from: noon, to: noon.addingTimeInterval(3600))
        XCTAssertEqual(listings.keys.sorted(), ["4k", "hd"])
        XCTAssertEqual(listings["4k"]?.map(\.title), ["Journal"])
        XCTAssertEqual(listings["4k"]?.first?.id, "4k:1705320000")
        XCTAssertEqual(listings["hd"]?.first?.id, "hd:1705320000")
        XCTAssertEqual(listings["4k"]?.first?.iconURL, URL(string: "http://pics.invalid/1.jpg"))
        XCTAssertEqual(listings["4k"]?.first?.detailsID, listings["hd"]?.first?.detailsID)
    }

    func test_onlyTheHoursAskedForAreListed() async throws {
        let guide = try await guide()
        let tomorrow = noon.addingTimeInterval(86_400)
        XCTAssertEqual(guide.listings(for: ["hd"], from: tomorrow, to: tomorrow.addingTimeInterval(60))["hd"]?.map(\.title), ["Demain"])
        XCTAssertTrue(guide.listings(for: ["hd"], from: noon.addingTimeInterval(7200), to: noon.addingTimeInterval(9000)).isEmpty)
        XCTAssertTrue(guide.covers("hd"))
        XCTAssertFalse(guide.covers("off"))
    }

    /// 60 programmes, so several blocks: each comes back as it was, and only from the hours asked for.
    func test_packedProgrammesComeBackWhole() {
        let programmes = (0..<60).map { (hour: Int) -> XMLTVParser.ParsedProgram in
            let start = noon.addingTimeInterval(TimeInterval(hour * 3600))
            return XMLTVParser.ParsedProgram(
                channelId: "TF1.fr", start: start, stop: start.addingTimeInterval(3600),
                title: "Été \(hour)", subtitle: hour == 1 ? "Pilot" : nil, description: "a = b", category: nil,
                icon: "http://pics.invalid/\(hour)", posterIcon: "http://pics.invalid/\(hour)", landscapeIcon: hour == 1 ? "http://pics.invalid/wide" : nil,
                episodeNum: nil, isNew: hour == 1, year: hour == 2 ? 1999 : nil)
        }
        let packed = PackedProgrammes(programmes, channelId: "TF1.fr")
        let all = packed.programmes(from: .distantPast, to: .distantFuture)
        XCTAssertEqual(all.map { "\($0)" }, programmes.map { "\($0)" })
        let shown = packed.programmes(from: noon.addingTimeInterval(23.5 * 3600), to: noon.addingTimeInterval(25 * 3600))
        XCTAssertEqual(shown.map(\.title), ["Été 23", "Été 24"])
    }

    func test_theSavedGuideIsForOneAddress() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let address = try XCTUnwrap(URL(string: "http://tv.invalid/xmltv.php?password=secret"))
        let file = SavedStationGuide.file(sourceId: "a", address: address, in: directory)
        XCTAssertFalse(file.path().contains("secret"))
        XCTAssertNotEqual(file, SavedStationGuide.file(sourceId: "a", address: directory, in: directory))
        SavedStationGuide(fetchedAt: noon, guide: try await guide(), channelIds: ["hd"], logos: [:]).write(to: file)
        let saved = try XCTUnwrap(SavedStationGuide(file: file))
        XCTAssertEqual(saved.fetchedAt, noon)
        XCTAssertEqual(saved.channelIds, ["hd"])
        XCTAssertEqual(saved.guide.listings(for: ["hd"], from: noon, to: noon.addingTimeInterval(60))["hd"]?.map(\.title), ["Journal"])
    }

    func test_aProgrammeKeepsAnIdOfItsOwn() throws {
        let own = UnifiedProgram(id: "game", channelId: "one", title: "Film", startTime: noon, endTime: noon.addingTimeInterval(60))
        let usual = UnifiedProgram(id: "one:1705320000", channelId: "one", title: "Film", startTime: noon, endTime: noon.addingTimeInterval(60))
        for programme in [own, usual] {
            let copy = try JSONDecoder().decode(UnifiedProgram.self, from: JSONEncoder().encode(programme))
            XCTAssertEqual(copy, programme)
            XCTAssertEqual(copy.id, programme.id)
        }
        XCTAssertEqual([own.id, usual.id], ["game", "one:1705320000"])
    }

    func test_aMovedAiringLeavesTheSourcesOwnIdBehind() {
        let airing = UnifiedProgram(id: "a", channelId: "one", title: "Film", startTime: noon, endTime: noon.addingTimeInterval(60),
                                    sourceGuid: "plex://episode/1", year: 1999)
        let moved = airing.moved(to: "two")
        XCTAssertNil(moved.sourceGuid)
        XCTAssertEqual(moved.year, 1999)
        XCTAssertEqual(airing.sourceGuid, "plex://episode/1")
    }
}
