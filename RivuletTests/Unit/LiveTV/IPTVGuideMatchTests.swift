// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

//
//  IPTVGuideMatchTests.swift
//  RivuletTests
//
//  A playlist channel finds its guide by tvg-id, tvg-name or name: exact id,
//  then id ignoring case, then display name. Repeated tvg-ids get distinct
//  ids and the same guide.
//

import XCTest
@testable import Rivulet

final class IPTVGuideMatchTests: XCTestCase {

    private let xmltv = """
    <?xml version="1.0" encoding="UTF-8"?>
    <tv>
      <channel id="ESPN.us"><display-name>ESPN</display-name></channel>
      <channel id="cnn.us"><display-name>CNN International</display-name></channel>
      <channel id="bbc1"><display-name>BBC One</display-name></channel>
      <channel id="tq"><display-name>Télé-Québec</display-name></channel>
      <programme start="20240115120000 +0000" stop="20240115130000 +0000" channel="ESPN.us"><title>SportsCenter</title></programme>
      <programme start="20240115120000 +0000" stop="20240115130000 +0000" channel="cnn.us"><title>News</title></programme>
      <programme start="20240115120000 +0000" stop="20240115130000 +0000" channel="bbc1"><title>EastEnders</title></programme>
    </tv>
    """

    func test_matchesExactIdThenIdIgnoringCaseThenDisplayName() async throws {
        let result = try await XMLTVParser().parse(data: Data(xmltv.utf8))

        let ids = result.guideIds(for: [
            "exact": ["ESPN.us"],
            "case": ["CNN.US"],
            "name": ["", "bbc one!"],
            "accents": ["tele quebec"],
            "byTvgName": ["missing", "ESPN.us"],
            "none": ["Unknown"],
        ])

        XCTAssertEqual(ids, ["exact": "ESPN.us", "case": "cnn.us", "name": "bbc1",
                             "accents": "tq", "byTvgName": "ESPN.us"])
    }

    /// Every candidate is tried as an exact id before any looser match.
    func test_exactIdOnAnyCandidateBeatsAnEarlierNameMatch() async throws {
        let result = try await XMLTVParser().parse(data: Data(xmltv.utf8))
        XCTAssertEqual(result.guideIds(for: ["c": ["BBC One", "cnn.us"]]), ["c": "cnn.us"])
    }

    func test_repeatedTvgIds_getSuffixedIds_andShareTheGuide() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let m3u = dir.appendingPathComponent("playlist.m3u")
        let epg = dir.appendingPathComponent("guide.xml")
        try """
        #EXTM3U
        #EXTINF:-1 tvg-id="ESPN.us",ESPN
        http://example.invalid/1
        #EXTINF:-1 tvg-id="ESPN.us",ESPN HD
        http://example.invalid/2
        #EXTINF:-1 tvg-id="ESPN.us",ESPN 4K
        http://example.invalid/3
        #EXTINF:-1,BBC One
        http://example.invalid/4
        """.write(to: m3u, atomically: true, encoding: .utf8)
        try xmltv.write(to: epg, atomically: true, encoding: .utf8)

        let provider = IPTVProvider(m3uURL: m3u, epgURL: epg, sourceId: "m3u:test", displayName: "Test")
        let channels = try await provider.refreshChannels()
        let espn = UnifiedChannel.makeId(sourceType: .genericM3U, sourceId: "m3u:test", channelId: "ESPN.us")
        let bbc = UnifiedChannel.makeId(sourceType: .genericM3U, sourceId: "m3u:test", channelId: "BBC One")
        XCTAssertEqual(channels.map(\.id), [espn, espn + "#1", espn + "#2", bbc])

        let guide = try await provider.fetchEPG(for: channels, startDate: .distantPast, endDate: .distantFuture)
        for id in [espn, espn + "#1", espn + "#2"] {
            XCTAssertEqual(guide[id]?.map(\.title), ["SportsCenter"], id)
        }
        XCTAssertEqual(guide[bbc]?.map(\.title), ["EastEnders"])
        XCTAssertNotEqual(guide[espn]?.first?.id, guide[espn + "#1"]?.first?.id)
    }

    /// The next launch takes the channels and the guide from the device; a refresh reads both again.
    func test_theNextLaunchReadsNothing() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let m3u = dir.appendingPathComponent("playlist.m3u"), epg = dir.appendingPathComponent("guide.xml")
        try "#EXTM3U\n#EXTINF:-1 tvg-name=\"ESPN.us\",Sports\nhttp://example.invalid/1\n".write(to: m3u, atomically: true, encoding: .utf8)
        try xmltv.write(to: epg, atomically: true, encoding: .utf8)
        // As the store calls it: on the actor itself, Swift picks the protocol's empty default.
        func discard(_ source: any LiveTVProvider) async { await source.discardGuideCache() }
        func launch() -> IPTVProvider { IPTVProvider(m3uURL: m3u, epgURL: epg, sourceId: "m3u:next", displayName: "Test") }

        let first = launch()
        let channels = try await first.fetchChannels()
        _ = try await first.fetchEPG(for: channels, startDate: .distantPast, endDate: .distantFuture)
        let saved = SavedStationGuide.file(sourceId: "m3u:next", address: epg)
        defer { try? FileManager.default.removeItem(at: saved) }
        for _ in 0..<200 where !FileManager.default.fileExists(atPath: saved.path()) { try await Task.sleep(for: .milliseconds(10)) }

        // Matched by the playlist's tvg-name, which the kept channels do not carry.
        let old = launch()
        await old.adopt(channels, readAt: Date(timeIntervalSinceNow: -7 * 86_400), folders: [], rules: FolderRules())
        await discard(old)
        let again = try await old.fetchEPG(for: channels, startDate: .distantPast, endDate: .distantFuture)
        XCTAssertEqual(again.values.first?.map(\.title), ["SportsCenter"])

        try FileManager.default.removeItem(at: m3u)
        try FileManager.default.removeItem(at: epg)
        let next = launch()
        await next.adopt(channels, readAt: Date(), folders: [], rules: FolderRules())
        let kept = try await next.fetchChannels()
        XCTAssertEqual(kept, channels)
        let guide = try await next.fetchEPG(for: kept, startDate: .distantPast, endDate: .distantFuture)
        XCTAssertEqual(guide.values.first?.map(\.title), ["SportsCenter"])

        await next.discardGuideCache(olderThan: 3600)
        let recent = try await next.fetchEPG(for: kept, startDate: .distantPast, endDate: .distantFuture)
        XCTAssertFalse(recent.isEmpty, "just read: a pull to refresh keeps it")
        await discard(next)
        let gone = try? await next.fetchEPG(for: kept, startDate: .distantPast, endDate: .distantFuture)
        XCTAssertTrue(gone?.isEmpty ?? true, "read again, and its file is gone")
    }

    /// A guide from yesterday shows at once; the new one is read behind it, and the store is told.
    func test_anOldGuideShowsWhileTheNextIsRead() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let m3u = dir.appendingPathComponent("playlist.m3u"), epg = dir.appendingPathComponent("guide.xml")
        try "#EXTM3U\n#EXTINF:-1 tvg-id=\"ESPN.us\",ESPN\nhttp://example.invalid/1\n".write(to: m3u, atomically: true, encoding: .utf8)
        try xmltv.write(to: epg, atomically: true, encoding: .utf8)
        let saved = SavedStationGuide.file(sourceId: "m3u:old", address: epg)
        defer { try? FileManager.default.removeItem(at: saved) }
        func launch() -> IPTVProvider { IPTVProvider(m3uURL: m3u, epgURL: epg, sourceId: "m3u:old", displayName: "Test") }
        func titles(_ source: IPTVProvider, _ channels: [UnifiedChannel]) async throws -> [String]? {
            try await source.fetchEPG(for: channels, startDate: .distantPast, endDate: .distantFuture).values.first?.map(\.title)
        }

        let channels = try await launch().fetchChannels()
        let guide = StationGuide(try await XMLTVParser().parse(data: Data(xmltv.utf8)), candidates: [channels[0].id: ["ESPN.us"]])
        func keep(from date: Date) {
            SavedStationGuide(fetchedAt: date, guide: guide, channelIds: [channels[0].id], logos: [:]).write(to: saved)
        }
        try xmltv.replacingOccurrences(of: "SportsCenter", with: "Playoffs").write(to: epg, atomically: true, encoding: .utf8)

        keep(from: Date(timeIntervalSinceNow: -20 * 3600))
        let source = launch(), told = expectation(forNotification: .liveTVGuideRenewed, object: nil)
        let shown = try await titles(source, channels)
        XCTAssertEqual(shown, ["SportsCenter"])
        await fulfillment(of: [told], timeout: 5)
        let renewed = try await titles(source, channels)
        XCTAssertEqual(renewed, ["Playoffs"])

        keep(from: Date(timeIntervalSinceNow: -5 * 86_400))
        let late = try await titles(launch(), channels)
        XCTAssertEqual(late, ["Playoffs"], "too old to show")
    }
}
