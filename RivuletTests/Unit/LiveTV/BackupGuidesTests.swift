// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class BackupGuidesTests: XCTestCase {
    private nonisolated static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var now: Date { Self.now }

    private func channel(_ id: String, _ name: String, source: LiveTVSourceType = .xtream) -> UnifiedChannel {
        UnifiedChannel(id: id, sourceType: source, sourceId: "s", name: name)
    }

    private func airing(_ title: String, on channelId: String) -> UnifiedProgram {
        UnifiedProgram(id: "\(channelId):x", channelId: channelId, title: title, startTime: now,
                       endTime: now.addingTimeInterval(3600), sourceGuid: "guid")
    }

    private nonisolated static func guide(_ id: String, name: String, title: String) -> XMLTVParser.ParseResult {
        XMLTVParser.ParseResult(
            channels: [id: .init(id: id, displayName: name, iconURL: nil)],
            programs: [id: [.init(channelId: id, start: now, stop: now.addingTimeInterval(3600), title: title,
                                  subtitle: nil, description: nil, category: nil, icon: nil, posterIcon: nil,
                                  landscapeIcon: nil, episodeNum: nil, isNew: false)]])
    }

    // MARK: Same station elsewhere

    func test_anEmptyChannelBorrowsItsStationsGuide() {
        let channels = [channel("hd", "FR: TF1 HD"), channel("4k", "FR: TF1 4K"), channel("tr", "TR: TF1")]
        let filled = GuideGaps.sharingBetweenSameStations(["hd": [airing("Journal", on: "hd")]], channels: channels)
        XCTAssertEqual(filled["4k"]?.map(\.title), ["Journal"])
        XCTAssertEqual(filled["4k"]?.first?.channelId, "4k")
        XCTAssertNil(filled["4k"]?.first?.sourceGuid)
        XCTAssertNil(filled["tr"], "another country's station keeps its empty guide")
    }

    func test_aServersOwnChannelsAreLeftAlone() {
        let channels = [channel("hd", "TF1"), channel("plex", "TF1", source: .plex)]
        let filled = GuideGaps.sharingBetweenSameStations(["hd": [airing("Journal", on: "hd")]], channels: channels)
        XCTAssertNil(filled["plex"])
    }

    // MARK: Reading

    private let first = BackupGuide(name: "One", url: URL(string: "https://one.invalid/g.xml")!)
    private let second = BackupGuide(name: "Two", url: URL(string: "https://two.invalid/g.xml")!)

    private func read(_ reader: BackupGuideReader, _ guides: [BackupGuide], _ channels: [UnifiedChannel],
                      at date: Date? = nil) async -> BackupGuideReader.Reading {
        await reader.read(guides, for: channels, from: now, to: now.addingTimeInterval(7200), now: date ?? now)
    }

    func test_theNextLaunchReadsTheGuideFromTheDevice() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let channels = [channel("a", "FR: TF1 HD")]
        let reader = BackupGuideReader(directory: directory) { _, _ in Self.guide("TF1.fr", name: "TF1", title: "One") }
        _ = await read(reader, [first], channels)
        let file = SavedStationGuide.file(sourceId: first.id, address: first.url, in: directory)
        for _ in 0..<200 where !FileManager.default.fileExists(atPath: file.path()) { try await Task.sleep(for: .milliseconds(10)) }

        let next = BackupGuideReader(directory: directory) { _, _ in throw URLError(.notConnectedToInternet) }
        let reading = await read(next, [first], channels)
        XCTAssertEqual(reading.listings["a"]?.map(\.title), ["One"])
        XCTAssertTrue(reading.failures.isEmpty)
    }

    func test_theSecondGuideFillsWhatTheFirstLacks() async {
        let reader = BackupGuideReader { url, _ in
            url.host() == "one.invalid" ? Self.guide("TF1.fr", name: "TF1", title: "One")
                : Self.guide("M6.fr", name: "M6", title: "Two")
        }
        let reading = await read(reader, [first, second], [channel("a", "FR: TF1 HD"), channel("b", "FR: M6 HD")])
        XCTAssertEqual(reading.listings["a"]?.map(\.title), ["One"])
        XCTAssertEqual(reading.listings["b"]?.map(\.title), ["Two"])
        XCTAssertTrue(reading.failures.isEmpty)
    }

    func test_aFailingGuideIsReportedOnceAndTheNextStillRead() async {
        let reader = BackupGuideReader { url, _ in
            if url.host() == "one.invalid" { throw XMLTVParseError.httpError(503) }
            return Self.guide("TF1.fr", name: "TF1", title: "Two")
        }
        let channels = [channel("a", "TF1")]
        let reading = await read(reader, [first, second], channels)
        XCTAssertEqual(reading.listings["a"]?.map(\.title), ["Two"])
        XCTAssertEqual(reading.failures.map(\.guide), [first])
        let again = await read(reader, [first, second], channels)
        XCTAssertTrue(again.failures.isEmpty, "not asked again right away")
    }

    func test_aGuideIsFetchedOnceUntilItAgesOrTheLineupGrows() async {
        let fetches = Counter()
        let reader = BackupGuideReader { _, _ in
            await fetches.increment()
            return Self.guide("TF1.fr", name: "TF1", title: "One")
        }
        let tf1 = channel("a", "TF1"), m6 = channel("b", "M6")
        _ = await read(reader, [first], [tf1])
        _ = await read(reader, [first], [tf1])
        var count = await fetches.value
        XCTAssertEqual(count, 1)
        _ = await read(reader, [first], [tf1, m6])
        count = await fetches.value
        XCTAssertEqual(count, 2)
        _ = await read(reader, [first], [tf1, m6], at: now.addingTimeInterval(7 * 3600))
        count = await fetches.value
        XCTAssertEqual(count, 3)
    }

    // MARK: List

    @MainActor
    func test_theListIsSavedAndReadBack() {
        var saved: String?
        let list = BackupGuideList(read: { saved }, write: { saved = $0 })
        list.add(first)
        list.add(second)
        list.add(BackupGuide(name: "Renamed", url: first.url))
        XCTAssertEqual(BackupGuideList(read: { saved }, write: { _ in }).guides.map(\.name), ["Renamed", "Two"])
        list.guides.forEach(list.remove)
        XCTAssertNil(saved)
    }
}

private actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}
