// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class ShowDownloadRulesTests: XCTestCase {
    private func episode(_ season: Int, _ number: Int, watched: Bool = false) -> MediaItem {
        MediaItem(
            ref: MediaItemRef(providerID: "emby:srv", itemID: "\(season)x\(number)"), kind: .episode, title: "", sortTitle: nil,
            overview: nil, year: nil, runtime: nil, parentRef: nil, grandparentRef: nil,
            episodeNumber: number, seasonNumber: season, childProgress: nil,
            userState: MediaUserState(isPlayed: watched, viewOffset: 0, isFavorite: false, lastViewedAt: nil),
            artwork: MediaArtwork(poster: nil, backdrop: nil, thumbnail: nil, logo: nil),
            parentArtwork: nil, grandparentArtwork: nil)
    }

    private func next(_ count: Int, of episodes: [MediaItem]) -> [String] {
        DownloadRules.nextToWatch(episodes, count: count).map(\.ref.itemID)
    }

    // MARK: - Next episodes

    func test_next_startsAfterTheLastWatchedAndCrossesSeasons() {
        let show = [episode(2, 1), episode(1, 1), episode(1, 2, watched: true), episode(1, 3), episode(2, 2)]
        XCTAssertEqual(next(3, of: show), ["1x3", "2x1", "2x2"], "a skipped first episode is not next")
    }

    func test_next_isTheBeginningOfANewShowWithoutItsSpecials() {
        XCTAssertEqual(next(2, of: [episode(0, 1), episode(1, 1), episode(1, 2), episode(1, 3)]), ["1x1", "1x2"])
    }

    func test_next_goesBackToSkippedEpisodesOnceTheLastIsWatched() {
        XCTAssertEqual(next(5, of: [episode(1, 1), episode(1, 2, watched: true)]), ["1x1"])
        XCTAssertEqual(next(5, of: [episode(1, 1, watched: true)]), [])
    }

    // MARK: - Deleting what was watched

    private func record(_ kind: MediaKind, state: DownloadState = .completed) -> DownloadRecord {
        DownloadRecord(providerID: "emby:srv", itemID: "1", quality: "original", state: state,
                       item: DownloadFixtures.item("1", kind: kind, providerID: "emby:srv"), metadata: PlexMetadata(ratingKey: "1"))
    }

    func test_watched_onlyAFinishedEpisodeGoesAndOnlyWhenAsked() {
        XCTAssertTrue(DownloadRules.deletesAfterWatching(record(.episode), enabled: true))
        XCTAssertFalse(DownloadRules.deletesAfterWatching(record(.episode), enabled: false))
        XCTAssertFalse(DownloadRules.deletesAfterWatching(record(.movie), enabled: true))
        XCTAssertFalse(DownloadRules.deletesAfterWatching(record(.episode, state: .downloading), enabled: true))
    }
}
