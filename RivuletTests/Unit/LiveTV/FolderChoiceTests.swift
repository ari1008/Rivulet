// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// Which folders of an IPTV source are read, what stays whatever the choice, and what the adult lock still sees.
@MainActor
final class FolderChoiceTests: XCTestCase {
    private func folder(_ title: String, _ source: String = "s") -> ChannelFolder { ChannelFolder(sourceId: source, title: title) }

    private func channel(_ id: String, _ folder: String?, isAdult: Bool? = nil) -> UnifiedChannel {
        UnifiedChannel(id: "xtream:s:\(id)", sourceType: .xtream, sourceId: "s", name: id, groupTitle: folder, isAdult: isAdult)
    }

    private func choice(_ countries: [String]) -> FolderChoice {
        var choice = FolderChoice(isOn: true)
        for country in countries { choice.set(true, country: country) }
        return choice
    }

    func test_offOrWithNothingChosenEverythingIsRead() {
        var off = choice(["fr"])
        off.isOn = false
        XCTAssertTrue(off.reads(folder("DE| SPORT")))
        XCTAssertTrue(FolderChoice(isOn: true).reads(folder("DE| SPORT")))
        XCTAssertEqual(off.effective, FolderChoice(isOn: true).effective)
    }

    func test_aCountryKeepsItsFoldersAndThoseOfNoKnownCountry() {
        let french = choice(["fr"])
        XCTAssertTrue(french.reads(folder("FR| SPORT")))
        XCTAssertFalse(french.reads(folder("DE| SPORT")))
        XCTAssertTrue(french.reads(folder("NEW THINGS")))
    }

    func test_aFolderIsChosenOverItsCountryUntilTheCountryIsChosenAgain() {
        var french = choice(["fr"])
        french.set(true, folder: folder("DE| SPORT"))
        french.set(false, folder: folder("FR| KIDS"))
        french.set(false, folder: folder("NEW THINGS"))
        XCTAssertTrue(french.reads(folder("DE| SPORT")))
        XCTAssertFalse(french.reads(folder("DE| SPORT", "other")), "another source's folder of that name")
        XCTAssertFalse(french.reads(folder("FR| KIDS")))
        XCTAssertFalse(french.reads(folder("NEW THINGS")))

        french.set(true, country: "fr")
        XCTAssertTrue(french.reads(folder("FR| KIDS")))
        XCTAssertFalse(french.reads(folder("NEW THINGS")))
        french.forget(sourceId: "s")
        XCTAssertTrue(french.reads(folder("NEW THINGS")))
    }

    func test_keptChannelsAreReadAndEveryFolderIsCounted() {
        var reader = FolderReader(FolderRules(choice: choice(["fr"]), kept: ["xtream:s:favorite"]))
        let read = [channel("a", "FR| SPORT"), channel("b", "DE| SPORT"), channel("favorite", "DE| SPORT"), channel("c", nil)]
            .filter { reader.reads($0) }
        XCTAssertEqual(read.map(\.name), ["a", "favorite", "c"])
        XCTAssertEqual(reader.folders.map(\.folder.title), ["FR| SPORT", "DE| SPORT"])
        XCTAssertEqual(reader.folders.map(\.channels), [1, 2])
    }

    func test_theFolderOfAFavoriteIsStillAdultWhenTheRestOfItIsNotRead() {
        let night = [channel("favorite", "DE| NIGHT"), channel("1", "DE| NIGHT", isAdult: true), channel("2", "DE| NIGHT", isAdult: true)]
        let folders = FolderReader.folders(of: night)
        XCTAssertTrue(LiveTVDataStore.adultContent(of: [night[0]], in: folders).folders.contains(folder("DE| NIGHT")))
        XCTAssertFalse(LiveTVDataStore.adultContent(of: [night[0]], in: [:]).folders.contains(folder("DE| NIGHT")), "why the counts are kept")
    }

    func test_channelsAreReadAgainForAnotherChoiceOrAChannelToKeepThatWasLeftOut() {
        let old = FolderRules(choice: choice(["fr"]), kept: ["xtream:s:a"])
        let lineup = [channel("a", nil), channel("b", nil)]
        func needs(_ new: FolderRules) -> Bool { new.needsReading(after: old, of: lineup, prefix: "xtream:s:") }

        XCTAssertFalse(needs(old))
        XCTAssertTrue(needs(FolderRules(choice: choice(["de"]), kept: old.kept)))
        XCTAssertFalse(needs(FolderRules(choice: old.choice, kept: ["xtream:s:a", "xtream:s:b"])), "it is there already")
        XCTAssertTrue(needs(FolderRules(choice: old.choice, kept: ["xtream:s:a", "xtream:s:left"])))
        XCTAssertFalse(needs(FolderRules(choice: old.choice, kept: ["xtream:other:left"])), "another source's")
    }

    func test_theFavoritesAndListsOfEveryoneAreKept() throws {
        let name = "FolderChoiceTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["one"], forKey: "liveTVFavoriteChannelIds")
        defaults.set(["two"], forKey: ViewerKeys.key("liveTVFavoriteChannelIds", viewer: "child"))
        let lists = ChannelListStore.Saved(lists: [ChannelList(id: "l", name: "Sport", channelIds: ["three"])])
        defaults.set(SyncMerge.encode(lists), forKey: ChannelListStore.storageKey)

        let store = FolderChoiceStore(defaults: defaults, inUse: { ["recorded"] })
        XCTAssertEqual(store.rules, FolderRules(), "nothing to keep while everything is read")
        store.choice = choice(["fr"])
        XCTAssertEqual(store.rules.kept, ["one", "two", "three", "recorded"])
        XCTAssertEqual(FolderChoiceStore(defaults: defaults, inUse: { [] }).choice, choice(["fr"]))
    }

    func test_homeCountriesComeFirst() {
        let folders = [("DE| SPORT", 2), ("FR| SPORT", 1), ("FR| KIDS", 3), ("MISC", 9)].map { FolderTally(folder: folder($0), channels: $1) }
        let countries = FolderCountry.all(in: folders, home: ["fr"], locale: Locale(identifier: "en_US"))
        XCTAssertEqual(countries, [FolderCountry(code: "fr", channels: 4), FolderCountry(code: "de", channels: 2)])
    }
}
