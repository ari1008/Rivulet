// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class OnlineSubtitleFinderTests: XCTestCase {
    private struct FakeSource: SubtitleSource {
        let kind: SubtitleSourceKind
        var found: Result<[OnlineSubtitle], SubtitleSourceError> = .success([])
        var file: Result<Data, SubtitleSourceError> = .success(srt())
        var delay: Duration = .zero

        func search(_ query: SubtitleQuery) async throws -> [OnlineSubtitle] {
            try await Task.sleep(for: delay)
            return try found.get()
        }
        func download(_ subtitle: OnlineSubtitle) async throws -> Data { try file.get() }
    }

    private var installed: [String] = []

    private func finder(_ sources: [FakeSource], _ query: SubtitleQuery = .movie()) -> OnlineSubtitleFinder {
        OnlineSubtitleFinder(languages: ["fr", "en"], timeout: .milliseconds(300), sources: { sources }, query: { _ in query },
                             install: { [weak self] _, online, _ in self?.installed.append(online.id); return true })
    }

    private func subtitle(_ source: SubtitleSourceKind, _ id: String, downloads: Int = 0) -> OnlineSubtitle {
        OnlineSubtitle(source: source, fileID: id, language: "fr", releases: ["Dune.2021.1080p.BluRay.x264-\(id)"], downloads: downloads)
    }

    func test_aSourceThatFailsOrHangsNeverHoldsTheOthers() async {
        let finder = finder([
            FakeSource(kind: .subdl, found: .success([subtitle(.subdl, "one")])),
            FakeSource(kind: .subSource, found: .failure(.wrongAccount)),
            FakeSource(kind: .openSubtitles, delay: .seconds(30)),
        ])
        await finder.start()
        XCTAssertEqual(finder.results.map(\.id), ["subdl:one"])
        XCTAssertEqual(finder.problems, [.subSource: .wrongAccount, .openSubtitles: .unreachable])
    }

    func test_takeNext_givesTheBestThenTheNextThenNothing() async {
        let finder = finder([FakeSource(kind: .subdl, found: .success([subtitle(.subdl, "less"), subtitle(.subdl, "more", downloads: 5000)]))])
        _ = await finder.takeNext()
        _ = await finder.takeNext()
        let last = await finder.takeNext()
        XCTAssertEqual(installed, ["subdl:more", "subdl:less"])
        XCTAssertEqual(last, .nothingLeft)
    }

    func test_takeNext_skipsOneThatCannotBeRead() async {
        let finder = finder([
            FakeSource(kind: .subdl, found: .success([subtitle(.subdl, "broken", downloads: 9000)]), file: .success(Data("<html>".utf8))),
            FakeSource(kind: .subSource, found: .success([subtitle(.subSource, "good")])),
        ])
        _ = await finder.takeNext()
        XCTAssertEqual(installed, ["subSource:good"])
    }

    func test_take_usesAnotherSourceWhenOneRefuses() async {
        let finder = finder([
            FakeSource(kind: .subdl, found: .success([subtitle(.subdl, "same")]), file: .failure(.dailyLimit)),
            FakeSource(kind: .openSubtitles, found: .success([subtitle(.openSubtitles, "same")])),
        ])
        _ = await finder.takeNext()
        XCTAssertEqual(finder.results.count, 1)
        XCTAssertEqual(installed, ["openSubtitles:same"])
    }

    func test_takeNext_saysWhyWhenEverythingFailed() async {
        let finder = finder([FakeSource(kind: .subdl, found: .failure(.unreachable))])
        let outcome = await finder.takeNext()
        XCTAssertEqual(outcome, .failed(.unreachable))
    }

    func test_aMovieWithoutAnAccountHasNoSource() async {
        let finder = finder([FakeSource(kind: .subvault)])
        await finder.start()
        XCTAssertFalse(finder.hasSources)
    }

    func test_change_putsTheLanguageFirstAndKeepsOneMore() async {
        let finder = finder([FakeSource(kind: .subdl)])
        await finder.change(to: "es")
        XCTAssertEqual(finder.languages, ["es", "en"])
        XCTAssertEqual(finder.phase, .done)
    }
}
