// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

final class SubtitleRankingTests: XCTestCase {
    private func subtitle(_ id: String, _ release: String? = nil, _ language: String = "fr", source: SubtitleSourceKind = .subdl,
                          _ change: (inout OnlineSubtitle) -> Void = { _ in }) -> OnlineSubtitle {
        var subtitle = OnlineSubtitle(source: source, fileID: id, language: language, releases: [release].compactMap { $0 })
        change(&subtitle)
        return subtitle
    }

    private func order(_ list: [OnlineSubtitle], _ query: SubtitleQuery = .movie()) -> [String] {
        SubtitleRanking.rank(list, for: query).map(\.subtitle.fileID)
    }

    // MARK: - Release names

    func test_releaseName_readsOriginGroupServiceAndCut() {
        let name = ReleaseName("Dune.2021.EXTENDED.1080p.AMZN.WEB-DL.DDP5.1.H.264-FLUX.mkv")
        XCTAssertEqual(name.origin, .web)
        XCTAssertEqual(name.service, "amzn")
        XCTAssertEqual(name.group, "flux")
        XCTAssertEqual(name.cuts, ["extended"])
    }

    func test_releaseName_aHyphenIsNotAlwaysAGroup() {
        XCTAssertNil(ReleaseName("Dune 2021 1080p WEB-DL").group)
        XCTAssertNil(ReleaseName("Dune.2021.Blu-Ray").group)
        XCTAssertNil(ReleaseName("Dexter - S08E02").group)
    }

    func test_releaseName_readsEpisodes() {
        XCTAssertEqual(ReleaseName("Dexter.S08E02.720p").episodes, [.init(season: 8, number: 2)])
        XCTAssertEqual(ReleaseName("Dexter 8x02").episodes, [.init(season: 8, number: 2)])
        XCTAssertEqual(ReleaseName("Lost.S01E01E02").episodes, [.init(season: 1, number: 1), .init(season: 1, number: 2)])
        XCTAssertTrue(ReleaseName("Dune.1920x1080.x264").episodes.isEmpty)
    }

    // MARK: - Order

    func test_rank_hashThenReleaseThenOriginThenPopularity() {
        XCTAssertEqual(order([
            subtitle("web", "Dune.2021.1080p.WEB-DL-EVO"),
            subtitle("popular") { $0.downloads = 90_000 },
            subtitle("disc", "Dune.2021.720p.BluRay.x264-OTHER"),
            subtitle("same", "Dune.2021.1080p.BluRay.x264-SPARKS"),
            subtitle("group", "Dune.2021.720p.BluRay.x264-SPARKS"),
            subtitle("hash", "Whatever") { $0.matchesHash = true },
        ]), ["hash", "same", "group", "disc", "popular", "web"])
    }

    func test_rank_preferredLanguageComesFirstEvenWithAWorseRelease() {
        XCTAssertEqual(order([subtitle("english", "Dune.2021.1080p.BluRay.x264-SPARKS", "en"),
                              subtitle("french", "Dune.2021.WEB-DL", "fr")]), ["french", "english"])
    }

    func test_rank_anotherCutOrSpeedFallsBelowAnUnknownRelease() {
        let ranked = SubtitleRanking.rank([
            subtitle("cut", "Dune.2021.EXTENDED.1080p.BluRay.x264-SPARKS"),
            subtitle("speed", "Dune.2021.1080p.BluRay.x264-OTHER") { $0.framesPerSecond = 25 },
            subtitle("unknown"),
        ], for: { var query = SubtitleQuery.movie(); query.framesPerSecond = 23.976; return query }())
        XCTAssertEqual(ranked.first?.subtitle.fileID, "unknown")
        XCTAssertEqual(ranked.first { $0.id == "subdl:cut" }?.match, .differentRelease)
        XCTAssertEqual(ranked.first { $0.id == "subdl:speed" }?.match, .differentRelease)
        XCTAssertEqual(ranked.first { $0.id == "subdl:unknown" }?.match, .unknown)
    }

    func test_rank_leavesOutAnotherEpisode() {
        XCTAssertEqual(order([subtitle("other", "Dexter.S08E03.WEB-DL"), subtitle("right", "Dexter.S08E02.WEB-DL"), subtitle("pack", "Dexter Season 8")],
                             .episode()), ["right", "pack"])
    }

    func test_rank_keepsTheEpisodesOwnNameAmongSeveral() {
        let two = OnlineSubtitle(source: .subdl, fileID: "1", language: "fr", releases: ["Dexter.S08E03.HDTV", "Dexter.S08E02.WEB-DL-NTb"])
        XCTAssertEqual(SubtitleRanking.rank([two], for: .episode()).first?.release, "Dexter.S08E02.WEB-DL-NTb")
    }

    // MARK: - Duplicates

    func test_rank_joinsCopiesFromSeveralSources_tightestQuotaLast() {
        let release = "Dune.2021.1080p.BluRay.x264-SPARKS"
        let ranked = SubtitleRanking.rank([
            subtitle("1", release, source: .openSubtitles) { $0.matchesHash = true },
            subtitle("2", release, source: .subdl), subtitle("3", release, source: .subSource),
        ], for: .movie())
        XCTAssertEqual(ranked.count, 1)
        XCTAssertEqual(ranked[0].match, .exact)
        XCTAssertEqual(ranked[0].copies.map(\.source), [.subdl, .subSource, .openSubtitles])
    }

    func test_rank_keepsTwoOfOneSource_andHearingImpairedApart() {
        let release = "Dune.2021.1080p.BluRay.x264-SPARKS"
        XCTAssertEqual(order([subtitle("1", release), subtitle("2", release),
                              subtitle("3", release, source: .subSource) { $0.isHearingImpaired = true }]).count, 3)
    }

    func test_rank_listsARepeatedSubtitleOnce() {
        XCTAssertEqual(order([subtitle("1", "WEB-DL"), subtitle("1", "WEB-DL")]), ["1"])
    }

    // MARK: - The best one

    func test_best_isInThePreferredLanguage_notForced_andNotTried() {
        let ranked = SubtitleRanking.rank([
            subtitle("forced", "Dune.2021.1080p.BluRay.x264-SPARKS") { $0.isForced = true },
            subtitle("first", "Dune.2021.720p.BluRay.x264-SPARKS"), subtitle("second"), subtitle("english", nil, "en"),
        ], for: .movie())
        XCTAssertEqual(SubtitleRanking.best(of: ranked, language: "fr")?.subtitle.fileID, "first")
        XCTAssertEqual(SubtitleRanking.best(of: ranked, language: "fr", except: ["subdl:first"])?.subtitle.fileID, "second")
        XCTAssertNil(SubtitleRanking.best(of: ranked, language: "fr", except: ["subdl:first", "subdl:second"]))
    }
}
