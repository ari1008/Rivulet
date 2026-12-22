// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

/// Two devices, one cloud: what each viewer built on either survives the first sync and later clashes.
@MainActor
final class SyncMergeTests: XCTestCase {
    @MainActor private struct Device {
        let defaults: UserDefaults
        let mirror: PreferenceMirror
        var lists: ChannelListStore { ChannelListStore(defaults: defaults) }
        var follows: SportFollowStore { SportFollowStore(defaults: defaults) }
    }

    private let suites = ["SyncMergeTests.ipad", "SyncMergeTests.tv"]
    private var cloud: FakeKeyValueStore!
    private var ipad: Device!
    private var tv: Device!

    override func setUp() async throws {
        cloud = FakeKeyValueStore()
        let devices = suites.map { suite in
            let defaults = UserDefaults(suiteName: suite)!
            defaults.removePersistentDomain(forName: suite)
            return Device(defaults: defaults, mirror: PreferenceMirror(defaults: defaults, domain: suite, store: cloud))
        }
        (ipad, tv) = (devices[0], devices[1])
    }

    override func tearDown() async throws {
        for suite in suites { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    }

    /// Passes on both devices until neither has anything to say, which must come quickly.
    private func settle(file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<3 { ipad.mirror.reconcile(); tv.mirror.reconcile() }
        let writes = cloud.writes
        XCTAssertEqual(ipad.mirror.reconcile(), [], file: file, line: line)
        XCTAssertEqual(tv.mirror.reconcile(), [], file: file, line: line)
        XCTAssertEqual(cloud.writes, writes, "the devices keep answering each other", file: file, line: line)
    }

    private func team(_ id: String) -> SportTeam {
        SportTeam(id: id, competitionId: "nba", name: id, shortName: id, logo: nil, color: nil)
    }

    func test_listsMadeOnBothDevicesBeforeTheFirstSyncAreKept() {
        ipad.lists.create(named: "Sport", with: ["xtream:a:1"])
        tv.lists.create(named: "Kids", with: ["xtream:a:2"])
        settle()
        for device in [ipad!, tv!] {
            XCTAssertEqual(Set(device.lists.lists.map(\.name)), ["Sport", "Kids"])
            XCTAssertEqual(device.lists.pins.count, 2)
        }
    }

    func test_channelsAddedToOneListOnBothDevicesAreKept() throws {
        let id = try XCTUnwrap(ipad.lists.create(named: "Sport", with: ["xtream:a:1"])).id
        settle()
        ipad.lists.toggle("xtream:a:2", in: id)
        tv.lists.toggle("xtream:a:3", in: id)
        settle()
        XCTAssertEqual(Set(ipad.lists.list(id)?.channelIds ?? []), ["xtream:a:1", "xtream:a:2", "xtream:a:3"])
        XCTAssertEqual(ipad.lists.lists, tv.lists.lists)
    }

    func test_aDeletedListGoesEverywhere() throws {
        let id = try XCTUnwrap(ipad.lists.create(named: "Sport", with: ["xtream:a:1"])).id
        settle()
        tv.lists.delete(id)
        settle()
        XCTAssertEqual(ipad.lists.lists, [])
        XCTAssertEqual(ipad.lists.pins, [])
    }

    func test_channelsAndFoldersNamedByAnAddressStayHome() throws {
        let home = "dispatcharr:dispatcharr:http://192.168.1.5:9191:7"
        let folder = PinnedCollection.folder(ChannelFolder(sourceId: "dispatcharr:http://192.168.1.5:9191", title: "FR"))
        let id = try XCTUnwrap(ipad.lists.create(named: "Sport", with: [home, "xtream:a:1"])).id
        ipad.lists.togglePin(folder)
        settle()
        XCTAssertEqual(tv.lists.list(id)?.channelIds, ["xtream:a:1"])
        XCTAssertFalse(String(decoding: try XCTUnwrap(cloud.values[ChannelListStore.storageKey] as? Data), as: UTF8.self).contains("192.168"))

        tv.lists.toggle("xtream:a:2", in: id)
        settle()
        XCTAssertEqual(Set(ipad.lists.list(id)?.channelIds ?? []), [home, "xtream:a:1", "xtream:a:2"])
        XCTAssertTrue(ipad.lists.isPinned(folder))
    }

    func test_teamsFollowedOnBothDevicesAreKept() {
        ipad.follows.toggle(team("espn/nba/1"))
        tv.follows.toggle(team("espn/nba/2"))
        settle()
        XCTAssertEqual(Set(ipad.follows.teams.map(\.id)), ["espn/nba/1", "espn/nba/2"])
        XCTAssertEqual(ipad.follows.teams, tv.follows.teams)

        ipad.follows.toggle(team("espn/nba/1"))
        settle()
        XCTAssertEqual(tv.follows.teams.map(\.id), ["espn/nba/2"])
    }

    func test_favoritesFromBothDevicesAreKept() {
        ipad.defaults.set(["xtream:a:1", "xtream:a:2"], forKey: "liveTVFavoriteChannelIds")
        tv.defaults.set(["xtream:a:3", "xtream:a:1"], forKey: "liveTVFavoriteChannelIds")
        settle()
        XCTAssertEqual(ipad.defaults.stringArray(forKey: "liveTVFavoriteChannelIds"), ["xtream:a:1", "xtream:a:2", "xtream:a:3"])
        XCTAssertEqual(tv.defaults.stringArray(forKey: "liveTVFavoriteChannelIds"), ["xtream:a:1", "xtream:a:2", "xtream:a:3"])
    }

    func test_anotherAppleAccountNeverReceivesTheLists() {
        ipad.lists.create(named: "Sport")
        ipad.mirror.holdLocalValues()
        tv.lists.create(named: "Theirs")
        tv.mirror.reconcile()
        settle()
        XCTAssertEqual(tv.lists.lists.map(\.name), ["Theirs"])
    }

    // MARK: Backup guides

    func test_aBackupGuideTravelsThroughTheVault() async throws {
        let guide = BackupGuide(name: "Mine", url: URL(string: "https://tv.invalid/xmltv.php?username=u&password=p")!)
        var changes = 0
        let here = BackupGuideList(read: { nil }, write: { _ in }), there = BackupGuideList(read: { nil }, write: { _ in })
        here.add(guide)

        let exports = await here.syncKind {}.export()
        let export = try XCTUnwrap(exports.first)
        XCTAssertFalse(export.id.contains("password"))
        var entry = SyncedAccounts.Entry(id: export.id, kind: export.kind, identity: nil, updatedAt: Date(), deleted: false, body: export.body)
        let kind = there.syncKind { changes += 1 }
        let outcome = await kind.adopt(entry)
        XCTAssertEqual(outcome, .adopted)
        XCTAssertEqual(there.guides, [guide])

        (entry.deleted, entry.body) = (true, nil)
        await kind.remove(entry)
        XCTAssertEqual(there.guides, [])
        XCTAssertEqual(changes, 2)
    }

}
