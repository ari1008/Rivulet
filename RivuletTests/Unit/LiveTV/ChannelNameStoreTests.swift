// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class ChannelNameStoreTests: XCTestCase {
    private let suite = "ChannelNameStoreTests"
    private var defaults: UserDefaults!
    private let tf1 = channel("1", "FR| TF1 FHD")
    private let tf1HD = channel("2", "FR| TF1 HD")

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    func testANewNameIsShownAndKept() {
        ChannelNameStore(defaults: defaults).rename(tf1, to: "  La Une ")
        let shown = ChannelNameStore(defaults: defaults).saved.applied(to: [tf1, tf1HD])
        XCTAssertEqual(shown.map(\.name), ["La Une", "FR| TF1 HD"])
        XCTAssertEqual(shown.map(\.providerName), ["FR| TF1 FHD", "FR| TF1 HD"])
    }

    func testABlankOrOriginalNameUndoesIt() {
        let store = ChannelNameStore(defaults: defaults)
        for undo in ["   ", tf1.providerName] {
            store.rename(tf1, to: "La Une")
            let renamed = store.saved.applied(to: [tf1])[0]
            store.rename(renamed, to: undo)
            XCTAssertEqual(store.saved.applied(to: [tf1]), [tf1])
        }
    }

    func testRenamingTwiceKeepsTheProvidersName() {
        XCTAssertEqual(tf1.renamed("A").renamed("B").providerName, "FR| TF1 FHD")
        XCTAssertEqual(tf1.renamed("A").withLogo(nil).withGroupRank(3).providerName, "FR| TF1 FHD")
    }

    func testARenamedChannelKeepsItsCopiesAndCountry() {
        let renamed = tf1.renamed("La Une")
        XCTAssertEqual(ChannelVariants.variants(of: renamed, in: [renamed, tf1HD]).map(\.id), ["1", "2"])
        XCTAssertEqual(ChannelVariants.label(for: renamed).title, "FHD")
        let france = CountryLineup(channels: [renamed, tf1HD], home: ["fr"]).countries.first
        XCTAssertEqual(france?.code, "fr")
        XCTAssertEqual(france?.stations.map(\.name), ["La Une"])
    }

    func testASavedChannelFromAnEarlierVersionStillOpens() throws {
        let saved = try JSONEncoder().encode(tf1)
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("replacedName"))
        XCTAssertEqual(try JSONDecoder().decode(UnifiedChannel.self, from: saved), tf1)
    }

    func testNamesSyncExceptThoseOfAChannelNamedByAnAddress() throws {
        let home = "dispatcharr:http://192.168.1.5:9191:7"
        let mine = try XCTUnwrap(SyncMerge.encode(ChannelNameStore.Saved(names: ["xtream:a:1": "Une", home: "Maison"])))
        let sent = SyncCatalog.outgoing(ChannelNameStore.storageKey, mine)
        XCTAssertEqual(SyncMerge.decode(ChannelNameStore.Saved.self, sent)?.names, ["xtream:a:1": "Une"])

        let theirs = SyncMerge.encode(ChannelNameStore.Saved(names: ["xtream:a:2": "Deux"]))
        let kept = SyncCatalog.incoming(ChannelNameStore.storageKey, cloud: theirs, local: mine)
        XCTAssertEqual(SyncMerge.decode(ChannelNameStore.Saved.self, kept)?.names, ["xtream:a:2": "Deux", home: "Maison"])
    }
}

private func channel(_ id: String, _ name: String) -> UnifiedChannel {
    UnifiedChannel(id: id, sourceType: .xtream, sourceId: "a", name: name, groupTitle: "FRANCE")
}
