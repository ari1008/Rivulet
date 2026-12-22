// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
@testable import Rivulet

enum CatalogFixtures {
    static func entry(_ title: String, kind: MediaKind = .movie, year: Int? = nil, genres: [String]? = nil, played: Bool = false,
                      providerID: String = "emby:srv", libraryID: String? = nil, credits: [CatalogCredit] = [],
                      studios: [String] = [], countries: [String] = [], tmdb: String? = nil,
                      poster: Bool = false, backdrop: Bool = false) -> CatalogEntry {
        CatalogEntry(
            item: MediaItem(
                ref: MediaItemRef(providerID: providerID, itemID: title), kind: kind, title: title, sortTitle: nil, overview: nil,
                year: year, runtime: nil, parentRef: nil, grandparentRef: nil, episodeNumber: nil, seasonNumber: nil,
                childProgress: nil,
                userState: MediaUserState(isPlayed: played, viewOffset: 0, isFavorite: false, lastViewedAt: nil),
                artwork: MediaArtwork(poster: poster ? URL(string: "http://emby.local/poster.jpg") : nil,
                                      backdrop: backdrop ? URL(string: "http://emby.local/backdrop.jpg") : nil,
                                      thumbnail: nil, logo: nil),
                parentArtwork: nil, grandparentArtwork: nil, genres: genres,
                externalIDs: tmdb.map { ["tmdb": $0] }, libraryID: libraryID),
            credits: credits, studios: studios, countries: countries)
    }

    static func credit(_ name: String, _ job: CatalogCredit.Job = .actor, photo: Bool = false) -> CatalogCredit {
        CatalogCredit(id: name, name: name, job: job, imageURL: photo ? URL(string: "http://emby.local/\(job.rawValue).jpg") : nil)
    }
}
