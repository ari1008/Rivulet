// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

extension SeerrTitle {
    /// The copy a signed-in server already has, the first server given winning. Asked of the servers and
    /// not of Seerr, which can say Available for a server that isn't signed in here.
    @MainActor
    func copy(on providers: [any MediaProvider], isShown: (MediaItem) -> Bool) async -> MediaItem? {
        let item = TMDBMediaMapper.item(TMDBListItem(
            id: id.tmdbID, title: title, overview: overview, posterPath: posterPath, backdropPath: backdropPath,
            releaseDate: releaseDate, voteAverage: voteAverage, mediaType: id.type == .movie ? .movie : .tv))
        let ownership = DiscoverOwnership()
        await ownership.check([[item]], providers: providers, isShown: isShown)
        return ownership.copies[item.ref]
    }
}
