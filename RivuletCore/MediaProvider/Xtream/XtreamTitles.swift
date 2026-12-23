// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// A film or a series as a panel's list gives it: enough for a tile, a search and a sort. The rest
/// comes with its details, one title at a time.
nonisolated struct XtreamTitle: Codable, Hashable, Sendable {
    let id: String
    /// As the panel writes it, without a trailing "(2021)" already told by `year`.
    let name: String
    /// Without the "FR - " panels put in front.
    let sortName: String
    let year: Int?
    let poster: String?
    let backdrop: String?
    /// Out of ten.
    let rating: Double?
    /// Unix time a film was added, or a series last changed.
    let added: Int
    let categories: [String]
    /// A film's file type, "mkv"; nil for a series.
    let container: String?
    let tmdb: String?
    /// Marked for adults by the panel.
    let isAdult: Bool
}

nonisolated struct XtreamCategory: Codable, Hashable, Sendable {
    let id: String
    let name: String
}

/// One half of a subscription's catalog: its films, or its series.
nonisolated struct XtreamShelf: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable, CaseIterable { case films, series }

    var titles: [XtreamTitle] = []
    var categories: [XtreamCategory] = []
}

/// What a panel says about one film.
nonisolated struct XtreamFilm: Equatable, Sendable {
    let about: XtreamAbout
    let file: XtreamFile
}

/// What a panel says about one series, with every episode.
nonisolated struct XtreamSeries: Equatable, Sendable {
    struct Season: Equatable, Sendable {
        let number: Int
        let name: String?
        let poster: String?
        let overview: String?
    }

    struct Episode: Equatable, Sendable {
        let id: String
        let season: Int
        let number: Int
        let title: String?
        let overview: String?
        let still: String?
        let releaseDate: String?
        let file: XtreamFile
    }

    let about: XtreamAbout
    let seasons: [Season]
    /// In viewing order.
    let episodes: [Episode]
}

nonisolated struct XtreamAbout: Equatable, Sendable {
    var overview: String?
    var poster: String?
    var backdrop: String?
    var releaseDate: String?
    var contentRating: String?
    var rating: Double?
    var genres: [String] = []
    var cast: [String] = []
    var directors: [String] = []
    var country: String?
    var trailer: String?
    var tmdb: String?
}

nonisolated struct XtreamFile: Equatable, Sendable {
    var container: String?
    /// Seconds.
    var duration: TimeInterval?
    /// Bits per second.
    var bitrate: Int?
    var videoCodec: String?
    var width: Int?
    var height: Int?
}
