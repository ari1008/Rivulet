// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// Whose Live TV it is, with the app's own stores: the sources follow who is here.
@MainActor
final class LiveTVOwnersTests: XCTestCase {
    private let store = LiveTVDataStore.shared, viewers = ViewerStore.shared
    private let home = URL(string: "http://home.invalid/list.m3u")!, own = URL(string: "http://own.invalid/list.m3u")!
    private var ids: (home: String, own: String) { (LiveTVDataStore.m3uSourceId(for: home), LiveTVDataStore.m3uSourceId(for: own)) }

    override func tearDown() async throws {
        viewers.use(Viewer.firstID)
        for viewer in viewers.viewers.filter({ !$0.isFirst }) { viewers.delete(viewer) }
        for id in [ids.home, ids.own] { await store.removeSource(id: id, scope: .thisDevice) }
        UserDefaults.standard.removeObject(forKey: ViewerStore.storageKey)
        viewers.reload()
    }

    private func add(_ url: URL) async throws {
        try await store.addingForWhoIsHere(id: LiveTVDataStore.m3uSourceId(for: url)) { await store.addM3USource(m3uURL: url, epgURL: nil, name: "TV") }
    }

    func test_sourcesFollowWhoIsHere() async throws {
        try await add(home)
        let lea = try XCTUnwrap(viewers.add("Léa")), tom = try XCTUnwrap(viewers.add("Tom"))

        viewers.use(lea.id)
        XCTAssertFalse(store.hasSource(id: ids.home))
        XCTAssertFalse(store.sources.contains { $0.id == ids.home }, "no Live TV tab for it")
        do {
            try await add(home)
            XCTFail("took the home's source")
        } catch {}
        try await add(own)
        XCTAssertTrue(store.hasSource(id: ids.own))
        XCTAssertTrue(store.isManagedHere(ids.own))
        XCTAssertFalse(store.isManagedHere(ids.home))

        viewers.use(tom.id)
        XCTAssertFalse(store.hasSource(id: ids.own))
        viewers.use(Viewer.firstID)
        XCTAssertTrue(store.hasSource(id: ids.home))
        XCTAssertFalse(store.hasSource(id: ids.own), "it is Léa's alone")
        XCTAssertTrue(store.isWithheld(id: ids.own), "kept for her")

        viewers.setSeesLiveTV(true, of: tom.id)
        viewers.use(tom.id)
        XCTAssertTrue(store.hasSource(id: ids.home))
        XCTAssertFalse(store.isManagedHere(ids.home))
    }

    func test_aPersonsSourcesLeaveWithThem() async throws {
        let lea = try XCTUnwrap(viewers.add("Léa"))
        viewers.use(lea.id)
        try await add(own)
        viewers.delete(try XCTUnwrap(viewers.active))
        for _ in 0..<50 where store.isWithheld(id: ids.own) || store.hasSource(id: ids.own) { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(store.isWithheld(id: ids.own) || store.hasSource(id: ids.own))
    }
}
