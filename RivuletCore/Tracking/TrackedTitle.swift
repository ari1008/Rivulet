// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// A movie, show or episode as the tracking services know it: by external ids, with the title and year to fall back on.
nonisolated struct TrackedTitle: Codable, Hashable, Identifiable, Sendable {
    struct IDs: Codable, Hashable, Sendable {
        var imdb: String?
        var tmdb: Int?
        var tvdb: Int?

        var isEmpty: Bool { imdb == nil && tmdb == nil && tvdb == nil }

        init(imdb: String? = nil, tmdb: Int? = nil, tvdb: Int? = nil) {
            self.imdb = imdb
            self.tmdb = tmdb
            self.tvdb = tvdb
        }

        /// The app's own form: lowercase source names.
        init(_ external: [String: String]) {
            imdb = external["imdb"].flatMap { $0.hasPrefix("tt") ? $0 : nil }
            tmdb = external["tmdb"].flatMap { Int($0) }
            tvdb = external["tvdb"].flatMap { Int($0) }
        }

        /// Plex's form: "tmdb://603".
        init(plex guids: [String]) {
            self.init(guids.reduce(into: [:]) { ids, guid in
                let parts = guid.components(separatedBy: "://")
                if parts.count == 2 { ids[parts[0].lowercased()] = parts[1] }
            })
        }
    }

    struct Episode: Codable, Hashable, Sendable {
        let season: Int
        let number: Int
        var ids = IDs()
    }

    enum Kind: String, Codable, Sendable { case movie, show }

    /// An episode is a `show` with `episode` set; `title`, `year` and `ids` are then the show's.
    let kind: Kind
    let title: String
    var year: Int?
    var ids: IDs
    var episode: Episode?

    /// The movie or the show itself, which is what a like or a rating is about.
    var whole: TrackedTitle {
        var copy = self
        copy.episode = nil
        return copy
    }

    /// Names the movie or show the same way from any page: its best id, else its title.
    var key: String {
        let id = ids.tmdb.map { "tmdb:\($0)" } ?? ids.imdb.map { "imdb:\($0)" } ?? ids.tvdb.map { "tvdb:\($0)" }
        return "\(kind.rawValue):\(id ?? title.lowercased())"
    }

    var id: String { key }

    /// No service can tell what this is without an id or a title.
    var isIdentified: Bool { !ids.isEmpty || !(episode?.ids.isEmpty ?? true) || !title.isEmpty }
}

nonisolated extension TrackedTitle {
    /// Nil for music, extras and anything else no service tracks.
    init?(_ detail: MediaItemDetail) {
        let item = detail.item
        let ids = IDs(detail.externalIDs.isEmpty ? item.externalIDs ?? [:] : detail.externalIDs)
        switch item.kind {
        case .movie: self.init(kind: .movie, title: item.title, year: item.year, ids: ids)
        case .show: self.init(kind: .show, title: item.title, year: item.year, ids: ids)
        case .episode:
            guard let season = item.seasonNumber, let number = item.episodeNumber, let show = item.seriesTitle else { return nil }
            self.init(kind: .show, title: show, ids: IDs(), episode: Episode(season: season, number: number, ids: ids))
        default: return nil
        }
    }

    /// The item a player holds, from any server.
    init?(_ item: PlexMetadata) {
        let ids = IDs(plex: ([item.guid] + (item.Guid ?? []).map(\.id)).compactMap { $0 })
        switch item.type {
        case "movie":
            guard let title = item.title else { return nil }
            self.init(kind: .movie, title: title, year: item.year, ids: ids)
        case "episode":
            guard let season = item.parentIndex, let number = item.index, let show = item.grandparentTitle else { return nil }
            // The episode's own year is not the show's, so it is left out.
            self.init(kind: .show, title: show, ids: IDs(plex: [item.grandparentGuid].compactMap { $0 }),
                      episode: Episode(season: season, number: number, ids: ids))
        default: return nil
        }
    }
}
