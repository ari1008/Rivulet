// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class FolderLockStoreTests: XCTestCase {
    private final class Box { var code: String? }

    private let suite = "FolderLockStoreTests"
    private var defaults: UserDefaults!
    private var box: Box!
    private let adults = ChannelFolder(sourceId: "a", title: "ADULTS")
    private let news = ChannelFolder(sourceId: "b", title: "NEWS")

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        box = Box()
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func store() -> FolderLockStore {
        FolderLockStore(defaults: defaults, vault: .init(read: { [box] in box?.code }, write: { [box] in box?.code = $0; return true }))
    }

    func testAFolderStaysLockedAfterARestart() {
        XCTAssertTrue(store().needsCode)
        XCTAssertTrue(store().lock(adults, newCode: "1234"))
        XCTAssertEqual(store().hidden, [adults])
        XCTAssertFalse(store().needsCode)
    }

    func testTheCodeOpensEveryFolderUntilLockedAgain() {
        let store = store()
        store.lock(adults, newCode: "1234")
        store.lock(news)
        XCTAssertEqual(store.open(with: "1111"), .wrongCode)
        XCTAssertEqual(store.hidden, [adults, news])
        XCTAssertEqual(store.open(with: "1234"), .opened)
        XCTAssertEqual(store.hidden, [])
        store.lockAgain()
        XCTAssertEqual(store.hidden, [adults, news])
    }

    func testFiveWrongCodesMakeTheNextOneWait() {
        let store = store(), now = Date()
        store.lock(adults, newCode: "1234")
        for _ in 0..<4 { XCTAssertEqual(store.open(with: "0000", now: now), .wrongCode) }
        let later = now.addingTimeInterval(60)
        XCTAssertEqual(store.open(with: "0000", now: now), .tooSoon(until: later))
        XCTAssertEqual(store.open(with: "1234", now: now.addingTimeInterval(59)), .tooSoon(until: later))
        XCTAssertEqual(store.open(with: "1234", now: later), .opened)
    }

    func testALockIsRemovedOnlyWhileOpen() {
        let store = store()
        store.lock(adults, newCode: "1234")
        store.removeLock(from: adults)
        XCTAssertFalse(store.changeCode(to: "9999"))
        XCTAssertEqual(store.folders, [adults])
        XCTAssertEqual(store.open(with: "1234"), .opened)
        XCTAssertTrue(store.changeCode(to: "9999"))
        store.removeLock(from: adults)
        XCTAssertEqual(store.folders, [])
        XCTAssertNil(box.code, "the last folder takes the code with it")
    }

    func testOnlyShortNumbersAreCodes() {
        XCTAssertEqual(["1234", "12345678"].filter(FolderLockStore.isValid), ["1234", "12345678"])
        XCTAssertEqual(["", "123", "123456789", "12a4", "١٢٣٤"].filter(FolderLockStore.isValid), [])
        XCTAssertFalse(store().lock(adults, newCode: "12"))
        XCTAssertEqual(store().folders, [])
    }

    func testARemovedSourceTakesItsLocksAway() {
        let store = store()
        store.lock(adults, newCode: "1234")
        store.lock(news)
        store.forget(sourceId: "a")
        XCTAssertEqual(store.hidden, [news])
        store.forget(sourceId: "b")
        XCTAssertTrue(store.needsCode)
    }

    func testALostCodeLocksNobodyOut() {
        store().lock(adults, newCode: "1234")
        box.code = nil
        XCTAssertEqual(store().hidden, [])
    }

    func testAFolderHoldsItsOwnSourcesChannels() {
        func channel(_ source: String, _ folder: String?) -> UnifiedChannel {
            UnifiedChannel(id: "1", sourceType: .xtream, sourceId: source, name: "X", groupTitle: folder)
        }
        let locked: Set = [adults]
        XCTAssertTrue(locked.holds(channel("a", " ADULTS ")))
        XCTAssertFalse(locked.holds(channel("b", "ADULTS")))
        XCTAssertFalse(locked.holds(channel("a", nil)))
    }

    func testSwipesPassOverALockedChannel() {
        func channel(_ name: String) -> UnifiedChannel { UnifiedChannel(id: name, sourceType: .xtream, sourceId: "a", name: name) }
        let page = [channel("A"), channel("B"), channel("C")]
        var surf = ChannelSurf(from: page[0], on: page, in: page)
        XCTAssertEqual(surf.step(forward: true, passing: { $0.name == "B" })?.name, "C")
    }
}
