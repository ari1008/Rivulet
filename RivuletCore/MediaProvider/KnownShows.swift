// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Synchronization

/// The shows and seasons a Jellyfin or Emby server has listed, and the show each season is of. Those servers list a
/// show's seasons and a season's episodes on two routes that want this first; it never changes, so asking again for
/// each page only costs a round trip.
nonisolated final class KnownShows: Sendable {
    /// A show is its own show.
    private let shows = Mutex<[String: String]>([:])

    func isShow(_ id: String) -> Bool { shows.withLock { $0[id] == id } }

    /// The show of the season `id`.
    func show(ofSeason id: String) -> String? { shows.withLock { $0[id] }.flatMap { $0 == id ? nil : $0 } }

    func note(_ id: String?, type: String?, seriesID: String?) {
        guard let id, let show = type == "Series" ? id : type == "Season" ? seriesID : nil else { return }
        shows.withLock { $0[id] = show }
    }
}
