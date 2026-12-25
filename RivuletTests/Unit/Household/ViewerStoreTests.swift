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
            XCTAssertEqual(SyncCatalog.isSynced(key), !ViewerKeys.staysHere.contains(base), key)
            XCTAssertEqual(ViewerKeys.base(of: key), base)
            // Apple counts 64 bytes for a key.
            XCTAssertLessThanOrEqual(key.utf8.count, 64, key)
        }
        XCTAssertTrue(SyncCatalog.isSynced(ViewerStore.storageKey))
        XCTAssertFalse(SyncCatalog.isSynced(ViewerKeys.activeKey))
        XCTAssertFalse(SyncCatalog.isSynced("liveTVEventSlots_viewer_A1B2C3D4"))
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

    // MARK: Entering

    /// One Emby server with these signed-in users, the first one in place.
    private final class FakeServer {
        var users: [String]
        var active: String
        var answers: [String: ServerUserSwitchResult] = [:]
        var password = "secret"
        init(_ users: [String]) { self.users = users; active = users[0] }

        var servers: ViewerServers {
            ViewerServers(servers: [.init(
                kind: .emby,
                users: { self.users.map { OtherServerKind.ServerUser(id: $0, name: $0, isActive: $0 == self.active) } },
                enterUser: { id in
                    if let answer = self.answers[id] { return answer }
                    self.active = id
                    return .switched
                },
                checkPassword: { _, typed in if typed != self.password { throw MediaProviderError.unauthorized } })])
        }
    }

    private func store(on server: FakeServer) -> ViewerStore {
        ViewerStore(defaults: defaults, switched: { _ in }, forget: { _ in }, servers: server.servers)
    }

    func test_peopleSavedBeforeCodesStillOpen() throws {
        let old = #"{"viewers":[{"id":"first","name":"Me"},{"id":"A","name":"Léa"}]}"#
        XCTAssertEqual(SyncMerge.decode(ViewerStore.Saved.self, Data(old.utf8))?.viewers.map(\.name), ["Me", "Léa"])
    }

    func test_aCodeOpensOnlyWithItsDigits() throws {
        XCTAssertNil(ViewerCode("123"))
        XCTAssertNil(ViewerCode("12a4"))
        let code = try XCTUnwrap(ViewerCode("0412"))
        XCTAssertTrue(code.matches("0412"))
        XCTAssertFalse(code.matches("0413"))
        XCTAssertNotEqual(code, ViewerCode("0412"), "each code has its own salt")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(code), as: UTF8.self).contains("0412"))
    }

    func test_enteringAsksForTheCodeAndWaitsAfterWrongOnes() async throws {
        let store = store(), guest = try XCTUnwrap(store.add("Léa"))
        store.setCode("0412", of: guest.id)
        let locked = try XCTUnwrap(store.viewers.last), now = Date(timeIntervalSince1970: 1_000)
        for _ in 0..<4 {
            let entry = await store.enter(locked, code: "0000", now: now)
            XCTAssertEqual(entry, .refused(.wrongCode))
        }
        let fifth = await store.enter(locked, code: "0000", now: now)
        XCTAssertEqual(fifth, .refused(.tooSoon(until: now + 60)))
        let early = await store.enter(locked, code: "0412", now: now + 30)
        XCTAssertEqual(early, .refused(.tooSoon(until: now + 60)))
        XCTAssertEqual(store.activeID, Viewer.firstID)
        let right = await store.enter(locked, code: "0412", now: now + 61)
        XCTAssertEqual(right, .entered)
        XCTAssertEqual(store.activeID, guest.id)
    }

    func test_enteringPutsTheServerOnThePersonsUser() async throws {
        let server = FakeServer(["parent", "lea"]), store = store(on: server)
        let lea = try XCTUnwrap(store.add("Léa")), tom = try XCTUnwrap(store.add("Tom"))
        store.setServerUser("lea", on: .emby, of: lea.id)
        _ = await store.enter(try XCTUnwrap(store.viewers.first { $0.id == lea.id }))
        XCTAssertEqual(server.active, "lea")
        _ = await store.enter(tom)
        XCTAssertEqual(server.active, "parent", "who has no user of their own shares the first person's")
        XCTAssertEqual(store.activeID, tom.id)
    }

    func test_aServerUserThatCannotBeEnteredChangesNothing() async throws {
        let server = FakeServer(["parent", "lea"]), store = store(on: server)
        let id = try XCTUnwrap(store.add("Léa")).id
        store.setServerUser("lea", on: .emby, of: id)
        server.answers["lea"] = .signInAgain
        let lea = try XCTUnwrap(store.viewers.last)
        guard case .failed = await store.enter(lea) else { return XCTFail("entered") }
        server.users = ["parent"]
        guard case .failed = await store.enter(lea) else { return XCTFail("entered without the user") }
        XCTAssertEqual(store.activeID, Viewer.firstID)
        XCTAssertEqual(server.active, "parent")
    }

    func test_theFirstPersonIsNeverLockedOut() async throws {
        let server = FakeServer(["parent", "lea"]), store = store(on: server)
        let id = try XCTUnwrap(store.add("Léa")).id
        store.setServerUser("lea", on: .emby, of: id)
        store.setCode("1111", of: Viewer.firstID)
        _ = await store.enter(try XCTUnwrap(store.viewers.last))
        server.answers["parent"] = .signInAgain
        XCTAssertEqual(store.recoveryAccount?.userName, "parent")
        await XCTAssertThrowsErrorAsync(try await store.forgetFirstCode(password: "wrong"))
        await XCTAssertThrowsErrorAsync(try await store.forgetFirstCode(password: ""))
        XCTAssertNotNil(store.first?.code)
        try await store.forgetFirstCode(password: "secret")
        let entry = await store.enter(try XCTUnwrap(store.first))
        XCTAssertEqual(entry, .entered)
    }

    // MARK: Children and Live TV

    private func home(plex: Bool = false) throws -> (store: ViewerStore, child: String, teen: String, adult: String) {
        let store = ViewerStore(defaults: defaults, switched: { [unowned self] in switches.append($0) }, forget: { _ in },
                                servers: ViewerServers(servers: []), hasPlex: { plex })
        let ids = try ["Tom", "Zoé", "Léa"].map { try XCTUnwrap(store.add($0)).id }
        store.setCode("1234", of: Viewer.firstID)
        store.setChildAge(8, of: ids[0])
        store.setChildAge(14, of: ids[1])
        return (store, ids[0], ids[1], ids[2])
    }

    func test_aChildNeedsTheFirstPersonsCode() throws {
        let store = store(), id = try XCTUnwrap(store.add("Tom")).id
        store.setChildAge(8, of: id)
        XCTAssertFalse(store.hasChildren)
        store.setCode("1234", of: Viewer.firstID)
        store.setChildAge(8, of: id)
        XCTAssertTrue(store.hasChildren)
        store.setCode(nil, of: Viewer.firstID)
        XCTAssertNotNil(store.first?.code, "it keeps the child in")
        store.setChildAge(nil, of: id)
        store.setCode(nil, of: Viewer.firstID)
        XCTAssertNil(store.first?.code)
    }

    func test_leavingAChildsProfileTakesACode() async throws {
        let home = try home(), store = home.store
        func viewer(_ id: String) throws -> Viewer { try XCTUnwrap(store.viewers.first { $0.id == id }) }
        let entered = await store.enter(try viewer(home.child))
        XCTAssertEqual(entered, .entered, "going into a child's profile is free")
        XCTAssertEqual(store.childAge, 8)
        for id in [home.adult, home.teen, Viewer.firstID] {
            let entry = await store.enter(try viewer(id), code: "0000", now: Date(timeIntervalSince1970: 0))
            XCTAssertEqual(entry, .refused(.wrongCode), id)
        }
        let out = await store.enter(try viewer(home.adult), code: "1234", now: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(out, .entered)
        XCTAssertNil(store.childAge)
        XCTAssertNil(store.codeHolder(for: try viewer(home.teen)))
    }

    func test_aChildChangesNobodysAccess() throws {
        let home = try home()
        home.store.use(home.child)
        home.store.setChildAge(nil, of: home.child)
        home.store.setSeesLiveTV(true, of: home.child)
        XCTAssertEqual(home.store.childAge, 8)
        XCTAssertFalse(home.store.seesLiveTV)
    }

    func test_noChildBesideAPlexAccount() async throws {
        let home = try home(plex: true)
        guard case .failed = await home.store.enter(try XCTUnwrap(home.store.viewers.first { $0.id == home.child })) else { return XCTFail("entered") }
        XCTAssertEqual(home.store.activeID, Viewer.firstID)
    }

    func test_liveTVIsGivenPersonByPerson() throws {
        let store = store()
        XCTAssertTrue(store.seesLiveTV)
        let id = try XCTUnwrap(store.add("Léa")).id
        XCTAssertFalse(try XCTUnwrap(store.viewers.last).seesLiveTV)
        store.setSeesLiveTV(false, of: Viewer.firstID)
        XCTAssertTrue(store.seesLiveTV)
        store.setSeesLiveTV(true, of: id)
        store.use(id)
        XCTAssertTrue(store.seesLiveTV)
        XCTAssertTrue(Viewer(id: "old", name: "Before the question").seesLiveTV)
    }

    /// Taken away on another device while they are here.
    func test_accessChangedElsewhereAppliesAtOnce() throws {
        let store = store(), id = try XCTUnwrap(store.add("Léa")).id
        store.use(id)
        switches = []
        var viewers = store.viewers
        viewers[1].watchesLiveTV = true
        defaults.set(SyncMerge.encode(ViewerStore.Saved(viewers: viewers)), forKey: ViewerStore.storageKey)
        store.reload()
        XCTAssertEqual(switches, [id])
        store.reload()
        XCTAssertEqual(switches, [id], "nothing changed since")
    }

    func test_languagesAreEachPersons() throws {
        let saved = TrackIntentStore.defaults
        defer { TrackIntentStore.defaults = saved }
        TrackIntentStore.defaults = defaults
        let store = store()
        TrackIntentStore.subtitleIntent = .off
        store.use(try XCTUnwrap(store.add("Léa")).id)
        XCTAssertEqual(TrackIntentStore.subtitleIntent, .off, "until they choose, the home's")
        TrackIntentStore.subtitleIntent = nil
        XCTAssertNil(TrackIntentStore.subtitleIntent)
        store.use(Viewer.firstID)
        XCTAssertEqual(TrackIntentStore.subtitleIntent, .off)
    }

    private func XCTAssertThrowsErrorAsync(_ work: @autoclosure () async throws -> Void, line: UInt = #line) async {
        do { try await work(); XCTFail("did not throw", line: line) } catch {}
    }
}
