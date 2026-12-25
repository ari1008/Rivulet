// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import CryptoKit
import XCTest
@testable import Rivulet

final class LiveTVDiskCacheTests: XCTestCase {
    private let directory = URL.temporaryDirectory.appending(path: "LiveTVDiskCacheTests", directoryHint: .isDirectory)
    private let key = SymmetricKey(size: .bits256)
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func cache(key: SymmetricKey? = nil) -> LiveTVDiskCache {
        let key = key ?? self.key
        return LiveTVDiskCache(directory: directory, key: { key })
    }

    private let channel = UnifiedChannel(
        id: "xtream:a:1", sourceType: .xtream, sourceId: "a", channelNumber: ChannelNumber("10.1"), name: "FR: TF1 HD",
        logoURL: URL(string: "https://logos.invalid/1.png"), streamURL: URL(string: "http://tv.invalid/live/user/secret/1.ts"),
        tvgId: "TF1.fr", groupTitle: "FR| TNT", isHD: true, httpHeaders: ["User-Agent": "x"], groupRank: 3,
        archive: ChannelArchive(days: 7, style: .xtream(timeZone: "Europe/Paris")))

    private func program(_ title: String, from start: TimeInterval, to end: TimeInterval) -> UnifiedProgram {
        UnifiedProgram(id: title, channelId: channel.id, title: title, startTime: now.addingTimeInterval(start * 3600),
                       endTime: now.addingTimeInterval(end * 3600))
    }

    func test_theLineupComesBackWhole() async {
        await cache().save(.init(channels: [channel], readAt: ["a": now]))
        let restored = await cache().lineup()
        XCTAssertEqual(restored.channels, [channel])
        XCTAssertEqual(restored.readAt, ["a": now])
    }

    func test_thePasswordIsNotReadableInTheFile() async throws {
        await cache().save(.init(channels: [channel], readAt: ["a": now]))
        let file = try Data(contentsOf: directory.appending(path: "channels"))
        XCTAssertNil(file.range(of: Data("secret".utf8)))
        let other = await cache(key: SymmetricKey(size: .bits256)).lineup().channels
        XCTAssertEqual(other, [])
    }

    func test_onlyTheComingDayOfTheGuideIsKept() async {
        let programs = [program("over", from: -2, to: -1), program("on", from: -1, to: 1),
                        program("tonight", from: 8, to: 9), program("later", from: 30, to: 31)]
        await cache().save(guide: [channel.id: programs, "gone": programs], through: now.addingTimeInterval(48 * 3600),
                           for: [channel.id], now: now)
        let guide = await cache().guide(now: now)
        XCTAssertEqual(guide?.programs.keys.sorted(), [channel.id])
        XCTAssertEqual(guide?.programs[channel.id]?.map(\.title), ["on", "tonight"])
        XCTAssertEqual(guide?.through, now.addingTimeInterval(24 * 3600))
        let nextWeek = await cache().guide(now: now.addingTimeInterval(7 * 86_400))
        XCTAssertNil(nextWeek)
    }

    func test_channelsShowingOneStationShareItOnceRestored() async {
        let listing = [program("on", from: -1, to: 1), program("next", from: 1, to: 2)]
        let guide = [channel.id: listing, "4k": listing.map { $0.moved(to: "4k") }]
        await cache().save(guide: guide, through: now.addingTimeInterval(6 * 3600), for: [channel.id, "4k"], now: now)
        let restored = await cache().guide(now: now)?.programs
        XCTAssertEqual(restored?["4k"]?.map(\.title), ["on", "next"])
        XCTAssertEqual(restored?["4k"]?.map(\.channelId), ["4k", "4k"])
        XCTAssertEqual(restored?["4k"]?.map(\.detailsID), restored?[channel.id]?.map(\.detailsID))
    }

    func test_nothingIsSavedWithoutAKey() async {
        let keyless = LiveTVDiskCache(directory: directory, key: { nil })
        await keyless.save(.init(channels: [channel]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path()))
    }

    func test_clearForgetsEverything() async {
        let cache = cache()
        await cache.save(.init(channels: [channel]))
        await cache.clear()
        let restored = await cache.lineup().channels
        XCTAssertEqual(restored, [])
    }
}
