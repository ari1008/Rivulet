// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class FreeGuidesTests: XCTestCase {
    private nonisolated static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let french = BackupGuide(name: "FR", url: URL(string: "https://fr.invalid/g.xml")!, country: "fr")
    private let american = BackupGuide(name: "US", url: URL(string: "https://us.invalid/g.xml")!, country: "us")

    private func channel(_ id: String, _ name: String, folder: String? = nil) -> UnifiedChannel {
        UnifiedChannel(id: id, sourceType: .xtream, sourceId: "s", name: name, groupTitle: folder)
    }

    private nonisolated static func guide(_ id: String, name: String) -> XMLTVParser.ParseResult {
        XMLTVParser.ParseResult(
            channels: [id: .init(id: id, displayName: name, iconURL: nil)],
            programs: [id: [.init(channelId: id, start: now, stop: now.addingTimeInterval(3600), title: id,
                                  subtitle: nil, description: nil, category: nil, icon: nil, posterIcon: nil,
                                  landscapeIcon: nil, episodeNum: nil, isNew: false)]])
    }

    func test_aGuideOnlyServesItsCountry() async {
        let reader = BackupGuideReader { url, _ in
            url.host() == "fr.invalid" ? Self.guide("beIN.SPORTS.1.fr", name: "beIN SPORTS 1") : Self.guide("ESPN.HD.us2", name: "ESPN HD")
        }
        let channels = [channel("fr", "FR| BEIN SPORTS 1 FHD"), channel("tr", "TR| BEIN SPORTS 1 FHD"), channel("us", "ESPN 4K", folder: "US| SPORTS")]
        let reading = await reader.read([french, american], for: channels, from: Self.now, to: Self.now.addingTimeInterval(3600), now: Self.now)
        XCTAssertEqual(reading.listings.mapValues { $0.map(\.title) }, ["fr": ["beIN.SPORTS.1.fr"], "us": ["ESPN.HD.us2"]])
    }

    func test_aGuideNobodyNeedsIsNotFetched() async {
        let reader = BackupGuideReader { _, _ in throw XMLTVParseError.httpError(500) }
        let reading = await reader.read([french], for: [channel("fr", "FR| TF1")], needing: [], from: Self.now,
                                        to: Self.now.addingTimeInterval(3600), now: Self.now)
        XCTAssertTrue(reading.failures.isEmpty)
    }

    func test_aGuideAddedByHandIsNotReadTwice() {
        let added = BackupGuide(name: "Mine", url: FreeGuides.all[0].url)
        XCTAssertEqual(FreeGuides.guides(besides: [added], countries: [], isEnabled: true).count, FreeGuides.everyday.count - 1)
        XCTAssertTrue(FreeGuides.guides(besides: [], countries: [], isEnabled: false).isEmpty)
    }

    func test_theRestOfTheWorldIsReadByCountry() {
        let read = FreeGuides.guides(besides: [], countries: ["ro", "it"], isEnabled: true)
        XCTAssertEqual(Set(read.dropFirst(FreeGuides.everyday.count).compactMap(\.country)), ["ro", "it"])
    }

    func test_everyCountryWithAGuideIsReadBackFromANameAndAnId() {
        for country in Set(FreeGuides.all.compactMap(\.country)) {
            let name = ChannelName(ChannelName.filing("LAT| CANAL 9 HD", under: country, isKnown: true))
            XCTAssertEqual(name.country, country)
            XCTAssertEqual(name.station, "canal9")
            XCTAssertEqual(ChannelName.country(ofGuideId: "Canal.9.\(country == "gb" ? "uk" : country)"), country)
        }
        XCTAssertNil(ChannelName("AR| BEIN SPORTS 1").country, "AR is Arabic, not Argentina")
        XCTAssertNotEqual(ChannelName(ChannelName.filing("AR| BEIN SPORTS 1", under: "fr", isKnown: false)).station, "beinsport1")
    }

    @MainActor
    func test_onlyTheCountriesTheScreenStopsOnAreKept() async throws {
        let suite = UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let added = expectation(description: "added")
        var countries: [String] = []
        let seen = FreeGuideCountries(defaults: defaults, settles: .milliseconds(50)) { countries = $0; added.fulfill() }
        for _ in 0..<40 { seen.appeared(channel("pl", "PL| TVN")) }
        for _ in 0..<40 { seen.appeared(channel("it", "IT| RAI 1")) }
        seen.appeared(channel("fr", "FR| TF1"))
        await fulfillment(of: [added], timeout: 2)
        XCTAssertEqual(countries, ["it"])
        XCTAssertEqual(FreeGuideCountries.saved(in: defaults), ["it"])
    }

    func test_stationsAreFoundUnderTheNamesTheGuidesUse() {
        func ids(_ name: String, _ id: String, _ display: String) -> [String] {
            GuideMatcher(channels: [id: .init(id: id, displayName: display, iconURL: nil)]).guideIds(for: [name])
        }
        XCTAssertEqual(ids("UK| BBC ONE FHD", "BBC.One.Lon.HD.uk", "BBC One Lon HD"), ["BBC.One.Lon.HD.uk"])
        XCTAssertEqual(ids("UK| SKY SPORTS MAIN EVENT 4K", "SkySpMainEvHD.uk", "SkySpMainEvHD"), ["SkySpMainEvHD.uk"])
        XCTAssertEqual(ids("US| FOX SPORTS 1 HD", "FS1.HD.us2", "FS1 HD"), ["FS1.HD.us2"])
        XCTAssertEqual(ids("US| A&E", "A.and.E.HD.East.us2", "A and E HD East"), ["A.and.E.HD.East.us2"])
        XCTAssertEqual(ids("ES| M+ LALIGA FHD", "M+.LALIGA.TV.es", "M+ LALIGA TV"), ["M+.LALIGA.TV.es"])
        XCTAssertEqual(ids("PT| SPORT TV 1 HD", "SPORT.TV1.HD.pt", "SPORT TV1 HD"), ["SPORT.TV1.HD.pt"])
        XCTAssertEqual(ids("UK| ESPN", "ESPN.HD.us2", "ESPN HD"), [])
    }

    func test_namesTheGuidesDressUpAreReadPlainly() {
        XCTAssertEqual(GuideName.plainNames(of: "Canal ESPN (Argentina)", in: "ar"), ["ESPN", "Canal ESPN"])
        XCTAssertEqual(GuideName.plainNames(of: "Canal ESPN 2 (Bolivia)", in: "ar"), [], "a neighbour's feed")
        XCTAssertEqual(GuideName.plainNames(of: "Canal 13 de Argentina (El Trece)", in: "ar"), ["Canal 13", "El Trece"])
        XCTAssertEqual(GuideName.plainNames(of: "São Paulo/SP  Globo HD", in: "br"), ["Globo HD"])
        XCTAssertEqual(GuideName.plainNames(of: "[121] Discovery Channel HD", in: "ke"), ["Discovery Channel HD"])
        XCTAssertEqual(GuideName.plainNames(of: "EN: MBC Action", in: "sa"), ["MBC Action"])
        XCTAssertEqual(GuideName.plainNames(of: "Canal+ Sport", in: "fr"), [])
        XCTAssertEqual(GuideName.plainNames(of: "TF1", in: "fr"), [])
    }

    func test_aNetworksStationIsFoundInAGuideThatNamesNoCountry() {
        func ids(_ name: String, _ display: String) -> [String] {
            GuideMatcher(channels: ["I5.1.gracenote.com": .init(id: "I5.1.gracenote.com", displayName: display, iconURL: nil)]).guideIds(for: [name])
        }
        XCTAssertEqual(ids("US| FOX HD", "FOX New York").count, 1)
        XCTAssertEqual(ids("US| FOX 5 ATLANTA HD", "FOX Atlanta").count, 1)
        XCTAssertEqual(ids("US| FOX 13 MEMPHIS", "US - FOX News Memphis").count, 1)
        XCTAssertEqual(ids("US| FOX HD", "FOX Atlanta"), [])
        XCTAssertEqual(ids("US| FOX NEWS", "FOX New York"), [])
        XCTAssertEqual(ids("TR| FOX HD", "US - FOX New York"), [])
    }

    func test_onlyPublicFilesAreKept() {
        XCTAssertTrue(FreeGuides.all.allSatisfy { FreeGuideFiles.keeps($0.url) })
        XCTAssertFalse(FreeGuideFiles.keeps(URL(string: "https://tv.invalid/xmltv.php?username=a&password=b")!))
        XCTAssertFalse(FreeGuideFiles.keeps(URL(string: "https://a:b@tv.invalid/guide.xml.gz")!))
    }

    func test_aFileIsKeptForHalfADay_andServesWhenTheSiteIsDown() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = french.url, down: FreeGuideFiles.Download = { _ in throw URLError(.timedOut) }
        let first = try await FreeGuideFiles.data(from: url, in: folder, download: { _ in Data([1]) })
        let kept = try await FreeGuideFiles.data(from: url, in: folder, download: { _ in Data([2]) })
        let stale = try await FreeGuideFiles.data(from: url, in: folder, now: Date(timeIntervalSinceNow: 86_400), download: down)
        XCTAssertEqual([first, kept, stale], [Data([1]), Data([1]), Data([1])])
        do {
            _ = try await FreeGuideFiles.data(from: url, in: folder, now: Date(timeIntervalSinceNow: 5 * 86_400), download: down)
            XCTFail("too old to use")
        } catch {}
    }
}
