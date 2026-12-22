// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Scores from the person's own accounts, for when the app's ratings service doesn't answer: it only knows
/// App Store copies, so a self-built app gets nothing from it.
nonisolated enum OwnRatings {
    /// MDBList first, which has every source; then Seerr, which has Rotten Tomatoes and IMDb.
    static func ratings(type: String, tmdbID: String) async -> [MediaRating] {
        let (mdblist, seerr) = await MainActor.run { (MDBListAccount.shared.client, SeerrSession.shared.client) }
        return await ratings(type: type, tmdbID: tmdbID, mdblist: mdblist, seerr: seerr)
    }

    static func ratings(type: String, tmdbID: String, mdblist: MDBListClient?, seerr: SeerrClient?) async -> [MediaRating] {
        if let found = try? await mdblist?.ratings(type: type, tmdbID: tmdbID), !found.isEmpty { return found }
        guard let id = Int(tmdbID) else { return [] }
        return (try? await seerr?.ratings(.init(type: type == "movie" ? .movie : .tv, tmdbID: id))) ?? []
    }
}
