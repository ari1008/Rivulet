// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import CryptoKit
import Foundation

/// Picks what the widgets show from Home's rows.
@MainActor
enum WidgetTitles {
    /// The large widget's two rows of four.
    static let limit = 8

    nonisolated struct Pick: Equatable, Sendable {
        var title: WidgetSnapshot.Title
        let posterURL: URL?
    }

    /// What was started first, then the Watchlist's titles found on a server.
    static func toWatch(continueWatching: [MediaItem], watchlist: [MediaItem]) -> [Pick] {
        picks(continueWatching + watchlist.filter { !$0.isFullyWatched })
    }

    /// The newest titles of each library in turn, so no library's additions bury another's.
    static func arrivals(_ shelves: [MediaHub]) -> [Pick] {
        let rows = shelves.filter { $0.id.lowercased().contains("recentlyadded") }.map(\.items)
        let longest = rows.map(\.count).max() ?? 0
        return picks((0..<longest).flatMap { index in rows.compactMap { $0.indices.contains(index) ? $0[index] : nil } })
    }

    /// One per show: an episode and its show are the same poster.
    private static func picks(_ items: [MediaItem]) -> [Pick] {
        var seen = Set<MediaItemRef>()
        return items
            .filter { seen.insert($0.grandparentRef ?? $0.parentRef ?? $0.ref).inserted }
            .prefix(limit)
            .map(pick)
    }

    private static func pick(_ item: MediaItem) -> Pick {
        let poster = item.grandparentArtwork?.poster ?? item.parentArtwork?.poster ?? item.artwork.poster
        // A Plex link goes to the selected server, as Top Shelf's do; the others name theirs.
        let link = RivuletLink(.detail, ratingKey: item.ref.itemID, server: item.ref.isPlex ? nil : item.ref.providerID)
        return Pick(title: .init(id: "\(item.ref.providerID)|\(item.ref.itemID)", name: item.seriesTitle ?? item.title,
                                 detail: item.episodeCode ?? item.year.map(String.init), link: link.url,
                                 progress: item.progressBarFraction, poster: poster.map(fileName)),
                    posterURL: poster)
    }

    /// The address can hold a token, so the file is named by its hash.
    private static func fileName(_ url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() + ".jpg"
    }
}
