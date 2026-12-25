// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class ChannelListsTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "ChannelListsTests"

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func channel(_ id: String, folder: String? = nil, source: String = "s1") -> UnifiedChannel {
        UnifiedChannel(id: id, sourceType: .xtream, sourceId: source, name: id, groupTitle: folder)
    }

    private lazy var catalog = ChannelCatalog(
        channels: [channel("tf1", folder: "FR| TNT"), channel("m6", folder: " FR| TNT "), channel("bein", folder: "FR| Sport"),
                   channel("espn", folder: "Sport", source: "s2"), channel("loose")],
        sourceNames: [("s2", "Second"), ("s1", "First"), ("gone", "Gone")])

    // MARK: Catalog

    func test_foldersKeepTheirSourceAndItsOrder() {
        XCTAssertEqual(catalog.sources.map(\.name), ["Second", "First"])
        XCTAssertEqual(catalog.sources[1].folders.map(\.title), ["FR| TNT", "FR| Sport"])
        XCTAssertEqual(catalog.channels(in: ChannelFolder(sourceId: "s1", title: "FR| TNT")).map(\.id), ["tf1", "m6"])
        XCTAssertEqual(catalog.channels(in: ChannelFolder(sourceId: "s1", title: "Sport")), [])
    }

    func test_folderSearchDropsSourcesWithNoMatch() {
        XCTAssertEqual(catalog.sources(matching: "tnt").map(\.name), ["First"])
        XCTAssertEqual(catalog.sources(matching: "sport").flatMap(\.folders).count, 2)
        XCTAssertEqual(catalog.sources(matching: " ").count, 2)
    }

    // MARK: Lists

    func test_listsAndPinsSurviveARelaunch() throws {
        let store = ChannelListStore(defaults: defaults)
        let list = try XCTUnwrap(store.create(named: " Sport FR ", with: ["bein"]))
        store.toggle("espn", in: list.id)
        store.togglePin(.folder(ChannelFolder(sourceId: "s1", title: "FR| TNT")))

        let reopened = ChannelListStore(defaults: defaults)
        XCTAssertEqual(reopened.lists, [ChannelList(id: list.id, name: "Sport FR", channelIds: ["bein", "espn"])])
        XCTAssertEqual(reopened.pins, [.list(id: list.id), .folder(ChannelFolder(sourceId: "s1", title: "FR| TNT"))])
    }

    func test_aBlankNameMakesNoList() {
        let store = ChannelListStore(defaults: defaults)
        XCTAssertNil(store.create(named: "  "))
        XCTAssertTrue(store.lists.isEmpty)
    }

    func test_aStationIsTakenOutWithAllItsCopies() throws {
        let store = ChannelListStore(defaults: defaults)
        let station = Station(id: "tf1", name: "TF1", copies: [channel("tf1-4k"), channel("tf1-hd")], logos: [])
        let id = try XCTUnwrap(store.create(named: "Matin", with: ["m6"])).id
        store.toggle(station, in: id)
        XCTAssertEqual(store.list(id)?.channelIds, ["m6", "tf1-4k"], "the best copy is added")
        store.toggle("tf1-hd", in: id)
        store.toggle(station, in: id)
        XCTAssertEqual(store.list(id)?.channelIds, ["m6"])
        XCTAssertFalse(store.holds(station, in: id))
    }

    func test_deletingAListUnpinsIt() throws {
        let store = ChannelListStore(defaults: defaults)
        let list = try XCTUnwrap(store.create(named: "Sport"))
        store.delete(list.id)
        XCTAssertTrue(store.lists.isEmpty)
        XCTAssertTrue(store.pins.isEmpty)
    }

    func test_reorderingPinsStopsAtTheEnds() throws {
        let store = ChannelListStore(defaults: defaults)
        let first = PinnedCollection.list(id: try XCTUnwrap(store.create(named: "A")).id)
        let second = PinnedCollection.list(id: try XCTUnwrap(store.create(named: "B")).id)
        store.movePin(second, up: true)
        XCTAssertEqual(store.pins, [second, first])
        store.movePin(second, up: true)
        XCTAssertEqual(store.pins, [second, first])
    }

    func test_reorderingAListKeepsMissingChannelsInPlace() throws {
        let store = ChannelListStore(defaults: defaults)
        let list = try XCTUnwrap(store.create(named: "A", with: ["a", "gone", "b"]))
        store.moveChannels(in: list.id, shown: ["a", "b"], fromOffsets: [1], toOffset: 0)
        XCTAssertEqual(store.list(list.id)?.channelIds, ["b", "gone", "a"])
    }

    // MARK: Page

    func test_myPageShowsFavoritesThenPinsInOrder() {
        let lists = [ChannelList(id: "l", name: "Sport US", channelIds: ["espn", "missing"]),
                     ChannelList(id: "empty", name: "Empty", channelIds: [])]
        let sections = LiveTVPage.sections(
            for: .mine, catalog: catalog, favorites: catalog.channels(withIds: ["m6"]), lists: lists,
            pins: [.list(id: "l"), .list(id: "empty"), .folder(ChannelFolder(sourceId: "s1", title: "FR| Sport"))])
        XCTAssertEqual(sections.map { $0.channels.map(\.id) }, [["m6"], ["espn"], ["bein"]])
        XCTAssertEqual(sections.dropFirst().map(\.title), ["Sport US", "FR| Sport"])
        XCTAssertEqual(LiveTVPage.headings(of: sections)[2], "FR| Sport")
    }

    func test_aFolderPageIsTitledAndAllChannelsIsNot() {
        func sections(_ scope: LiveTVScope) -> [ChannelSection] {
            LiveTVPage.sections(for: scope, catalog: catalog, favorites: [], lists: [], pins: [])
        }
        let folder = sections(.folder(ChannelFolder(sourceId: "s2", title: "Sport")))
        XCTAssertEqual(folder, [ChannelSection(scope: .folder(ChannelFolder(sourceId: "s2", title: "Sport")), title: "Sport",
                                                stations: catalog.channels(withIds: ["espn"]).map(Station.init))])
        XCTAssertTrue(LiveTVPage.headings(of: sections(.allChannels)).isEmpty)
    }
}
