// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class ViewerStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var switches: [String?] = []
    private var forgotten: [String] = []

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "ViewerStoreTests")
        defaults.removePersistentDomain(forName: "ViewerStoreTests")
    }

    private func store() -> ViewerStore {
        ViewerStore(defaults: defaults, switched: { [unowned self] in switches.append($0) }, forget: { [unowned self] in forgotten.append($0) })
    }

    private func team(_ id: String) -> SportTeam {
        SportTeam(id: id, competitionId: "nba", name: id, shortName: id, logo: nil, color: nil)
    }

    func test_theFirstPersonKeepsTheirSettings() throws {
        let follows = SportFollowStore(defaults: defaults), store = store()
        follows.toggle(team("bulls"))
        let guest = try XCTUnwrap(store.add(" Léa "))
        XCTAssertEqual(store.viewers.map(\.name).last, "Léa")
        XCTAssertEqual(store.activeID, Viewer.firstID)

        store.use(guest.id)
        follows.reload()
        XCTAssertTrue(follows.teams.isEmpty)
        XCTAssertNil(defaults.data(forKey: ViewerKeys.key(SportFollowStore.storageKey, viewer: guest.id)), "Looking is not a change")
        follows.toggle(team("heat"))

        store.use(Viewer.firstID)
        follows.reload()
        XCTAssertEqual(follows.teams.map(\.id), ["bulls"])
        XCTAssertEqual(switches, [guest.id, nil])
    }

    func test_everyStoreFollowsThePerson() throws {
        let store = store(), scores = ScoreGuard(defaults: defaults), lists = ChannelListStore(defaults: defaults)
        scores.isOn = true
        scores.reveal("seen")
        lists.create(named: "Mine")
        store.use(try XCTUnwrap(store.add("Léa")).id)
        scores.reload()
        lists.reload()
        XCTAssertFalse(scores.isOn)
        XCTAssertTrue(scores.revealedIds.isEmpty)
        XCTAssertTrue(lists.lists.isEmpty)
        store.use(Viewer.firstID)
        scores.reload()
        lists.reload()
        XCTAssertTrue(scores.isOn)
        XCTAssertEqual(scores.revealedIds, ["seen"])
        XCTAssertEqual(lists.lists.map(\.name), ["Mine"])
    }

    func test_deletingAPersonRemovesWhatTheyHad() throws {
        let store = store(), guest = try XCTUnwrap(store.add("Léa"))
        store.use(guest.id)
        let key = ViewerKeys.current(SportFollowStore.storageKey, in: defaults)
        SportFollowStore(defaults: defaults).toggle(team("heat"))
        XCTAssertNotNil(defaults.data(forKey: key))
        store.delete(guest)
        XCTAssertNil(defaults.data(forKey: key))
        XCTAssertEqual(store.activeID, Viewer.firstID)
        XCTAssertEqual(forgotten, [guest.id])
        store.delete(store.viewers[0])
        XCTAssertEqual(store.viewers.map(\.id), [Viewer.firstID])
    }

    func test_aPersonDeletedOnAnotherDeviceIsLeft() throws {
        let store = store(), guest = try XCTUnwrap(store.add("Léa"))
        store.use(guest.id)
        defaults.set(SyncMerge.encode(ViewerStore.Saved(viewers: [Viewer(id: Viewer.firstID, name: "Me")])), forKey: ViewerStore.storageKey)
        store.reload()
        XCTAssertEqual(store.activeID, Viewer.firstID)
        XCTAssertNil(defaults.string(forKey: ViewerKeys.activeKey))
    }

    func test_blankNamesAreRefused() {
        let store = store()
        XCTAssertNil(store.add("  "))
        XCTAssertTrue(store.viewers.isEmpty)
    }

    // MARK: iCloud

    func test_everyonesKeysSyncAndWhoIsHereDoesNot() {
        for base in ViewerKeys.personal {
            let key = ViewerKeys.key(base, viewer: "A1B2C3D4")
            // Watched IPTV films stay on the device: iCloud's key-value store is too small for them.
            XCTAssertEqual(SyncCatalog.isSynced(key), base != XtreamWatchStore.storageKey, key)
            XCTAssertEqual(ViewerKeys.base(of: key), base)
            // Apple counts 64 bytes for a key.
            XCTAssertLessThanOrEqual(key.utf8.count, 64, key)
        }
        XCTAssertTrue(SyncCatalog.isSynced(ViewerStore.storageKey))
        XCTAssertFalse(SyncCatalog.isSynced(ViewerKeys.activeKey))
        XCTAssertFalse(SyncCatalog.isSynced("liveTVRecents_viewer_A1B2C3D4"))
        XCTAssertFalse(SyncCatalog.isSynced(SportFollowStore.storageKey + "_viewer_"))
    }

    func test_aPersonsChannelsJoinAndKeepAddressesHome() throws {
        let key = ViewerKeys.key("liveTVFavoriteChannelIds", viewer: "A1B2C3D4")
        XCTAssertEqual(SyncCatalog.outgoing(key, ["xtream:a:1", "dispatcharr:http://192.168.1.2:1"]) as? [String], ["xtream:a:1"])
        XCTAssertEqual(SyncMerge.merged(key, local: ["a"], cloud: ["b"]) as? [String], ["b", "a"])
        let follows = ViewerKeys.key(SportFollowStore.storageKey, viewer: "A1B2C3D4")
        let mine = try XCTUnwrap(SyncMerge.encode(SportFollowStore.Saved(teams: [team("heat")])))
        let theirs = try XCTUnwrap(SyncMerge.encode(SportFollowStore.Saved(teams: [team("bulls")])))
        let joined = SyncMerge.decode(SportFollowStore.Saved.self, SyncMerge.merged(follows, local: mine, cloud: theirs))
        XCTAssertEqual(joined?.teams.map(\.id), ["bulls", "heat"])
    }

    func test_peopleAddedOnTwoDevicesAreAllKept() {
        let me = Viewer(id: Viewer.firstID, name: "Me")
        let a = ViewerStore.Saved(viewers: [me, Viewer(id: "A", name: "Léa")]), b = ViewerStore.Saved(viewers: [me, Viewer(id: "B", name: "Tom")])
        XCTAssertEqual(a.joined(with: b).viewers.map(\.name), ["Me", "Léa", "Tom"])
    }
}
