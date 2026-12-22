// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class ArchiveCheckTests: XCTestCase {
    private func channel(_ name: String, _ file: String, archive: Bool = true) -> UnifiedChannel {
        UnifiedChannel(id: name, sourceType: .xtream, sourceId: "s", name: name,
                       streamURL: URL(string: "http://tv.example/live/u/p/\(file)"),
                       archive: archive ? ChannelArchive(days: 3, style: .xtream(timeZone: nil)) : nil)
    }

    private func source(of channel: UnifiedChannel, in all: [UnifiedChannel], answering file: String) async -> String? {
        await ArchiveCheck.source(for: channel, in: all) { $0.url?.lastPathComponent == file }?.name
    }

    func test_theChannelsOwnArchiveComesFirst() async {
        let all = [channel("CA| TSN 2 FHD", "1.ts"), channel("CA| TSN 2 HD", "2.ts")]
        let found = await ArchiveCheck.source(for: all[1], in: all) { _ in true }
        XCTAssertEqual(found?.name, "CA| TSN 2 HD")
    }

    func test_aCopyStandsInForAnArchiveThatDoesNotAnswer() async {
        let all = [channel("CA| TSN 2 FHD", "1.ts"), channel("CA| TSN 2 HD", "2.ts"), channel("CA| TSN 2 4K", "3.ts", archive: false)]
        let announced = await source(of: all[0], in: all, answering: "2.ts")
        XCTAssertEqual(announced, "CA| TSN 2 HD")
        let without = await source(of: all[2], in: all, answering: "2.ts")
        XCTAssertEqual(without, "CA| TSN 2 HD")
    }

    func test_noArchiveThatAnswersMeansLive() async {
        let all = [channel("CA| TSN 2 FHD", "1.ts")]
        let found = await source(of: all[0], in: all, answering: "none")
        XCTAssertNil(found)
        let playlist = [channel("CA| TSN 2 HD", "2.m3u8")]
        let single = await source(of: playlist[0], in: playlist, answering: "2.m3u8")
        XCTAssertNil(single, "a playlist can't be fetched as one file")
    }
}
