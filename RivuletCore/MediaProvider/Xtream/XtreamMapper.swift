// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The item ids of a subscription's titles. An episode names its series: a panel only finds one through the other.
nonisolated enum XtreamItemID: Equatable, Sendable {
    case film(String)
    case show(String)
    case season(show: String, number: Int)
    case episode(show: String, id: String)

    init?(_ itemID: String) {
        let parts = itemID.split(separator: ":").map(String.init)
        switch (parts.first, parts.count) {
        case ("movie", 2): self = .film(parts[1])
        case ("show", 2): self = .show(parts[1])
        case ("season", 3):
            guard let number = Int(parts[2]) else { return nil }
            self = .season(show: parts[1], number: number)
        case ("episode", 3): self = .episode(show: parts[1], id: parts[2])
        default: return nil
        }
    }

    var itemID: String {
        switch self {
        case .film(let id): "movie:\(id)"
        case .show(let id): "show:\(id)"
        case .season(let show, let number): "season:\(show):\(number)"
        case .episode(let show, let id): "episode:\(show):\(id)"
        }
    }
}

/// A panel's titles as the items every screen shows, without what was watched of them.
nonisolated struct XtreamMapper: Sendable {
    let providerID: String

    func ref(_ id: XtreamItemID) -> MediaItemRef { MediaItemRef(providerID: providerID, itemID: id.itemID) }

    // MARK: Lists

    func item(_ title: XtreamTitle, _ kind: XtreamShelf.Kind) -> MediaItem {
        MediaItem(
            ref: ref(kind == .films ? .film(title.id) : .show(title.id)), kind: kind == .films ? .movie : .show,
            title: title.name, sortTitle: title.sortName, overview: nil, year: title.year, runtime: nil,
            parentRef: nil, grandparentRef: nil, episodeNumber: nil, seasonNumber: nil, childProgress: nil,
            userState: Self.unwatched, artwork: Self.artwork(poster: title.poster, backdrop: title.backdrop),
            parentArtwork: nil, grandparentArtwork: nil,
            externalIDs: title.tmdb.map { ["tmdb": $0] }, libraryID: kind.rawValue,
            addedAt: title.added > 0 ? Date(timeIntervalSince1970: TimeInterval(title.added)) : nil)
    }

    // MARK: Details

    /// What the list said, completed by the details. `title` is nil for one no longer listed.
    func film(_ id: String, _ film: XtreamFilm?, listed title: XtreamTitle?) -> MediaItem {
        detailed(.film(id), .movie, about: film?.about, listed: title, runtime: film?.file.duration, library: .films)
    }

    func show(_ id: String, _ series: XtreamSeries?, listed title: XtreamTitle?) -> MediaItem {
        detailed(.show(id), .show, about: series?.about, listed: title, runtime: nil, library: .series)
    }

    private func detailed(_ id: XtreamItemID, _ kind: MediaKind, about: XtreamAbout?, listed title: XtreamTitle?,
                          runtime: TimeInterval?, library: XtreamShelf.Kind) -> MediaItem {
        MediaItem(
            ref: ref(id), kind: kind, title: title?.name ?? "", sortTitle: title?.sortName, overview: about?.overview,
            year: title?.year ?? about?.releaseDate.flatMap { Int($0.prefix(4)) }, releaseDate: about?.releaseDate,
            contentRating: about?.contentRating, runtime: runtime,
            parentRef: nil, grandparentRef: nil, episodeNumber: nil, seasonNumber: nil, childProgress: nil,
            userState: Self.unwatched,
            artwork: Self.artwork(poster: about?.poster ?? title?.poster, backdrop: about?.backdrop ?? title?.backdrop),
            parentArtwork: nil, grandparentArtwork: nil, genres: about?.genres.nilIfEmpty,
            externalIDs: (about?.tmdb ?? title?.tmdb).map { ["tmdb": $0] }, libraryID: library.rawValue)
    }

    func season(_ season: XtreamSeries.Season, of show: MediaItem, showID: String) -> MediaItem {
        MediaItem(
            ref: ref(.season(show: showID, number: season.number)), kind: .season, title: Self.name(season), sortTitle: nil,
            overview: season.overview, year: nil, runtime: nil, parentRef: show.ref, grandparentRef: nil, seriesTitle: show.title,
            episodeNumber: nil, seasonNumber: season.number, childProgress: nil, userState: Self.unwatched,
            artwork: Self.artwork(poster: season.poster ?? show.artwork.poster?.absoluteString, backdrop: show.artwork.backdrop?.absoluteString),
            parentArtwork: show.artwork, grandparentArtwork: nil, libraryID: show.libraryID)
    }

    func episode(_ episode: XtreamSeries.Episode, of show: MediaItem, showID: String) -> MediaItem {
        MediaItem(
            ref: ref(.episode(show: showID, id: episode.id)), kind: .episode, title: Self.name(episode, of: show.title), sortTitle: nil,
            overview: episode.overview, year: episode.releaseDate.flatMap { Int($0.prefix(4)) }, releaseDate: episode.releaseDate,
            runtime: episode.file.duration, parentRef: ref(.season(show: showID, number: episode.season)), grandparentRef: show.ref,
            seriesTitle: show.title, episodeNumber: episode.number, seasonNumber: episode.season, childProgress: nil,
            userState: Self.unwatched,
            artwork: MediaArtwork(poster: nil, backdrop: show.artwork.backdrop, thumbnail: Self.url(episode.still), logo: nil),
            parentArtwork: nil, grandparentArtwork: show.artwork, libraryID: show.libraryID)
    }

    private static func name(_ season: XtreamSeries.Season) -> String {
        season.name ?? (season.number == 0 ? String(localized: "Specials") : String(localized: "Season \(season.number)"))
    }

    /// Panels name an episode "FR - Dark - S01E02 - Lies", or only "Dark S01E02": what follows the number is its
    /// name, else it is known by its number.
    static func name(_ episode: XtreamSeries.Episode, of show: String) -> String {
        let numbered = String(localized: "Episode \(episode.number)")
        guard let title = episode.title else { return numbered }
        guard let code = title.range(of: #"S\d{1,2}\s?E\d{1,4}"#, options: [.regularExpression, .caseInsensitive]) else { return title }
        let rest = title[code.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " -:|.").union(.whitespaces))
        return rest.isEmpty ? numbered : rest
    }

    func detail(_ item: MediaItem, about: XtreamAbout?, sources: [MediaSource], next: MediaItem?) -> MediaItemDetail {
        let isMovie = item.kind == .movie
        func people(_ names: [String]) -> [MediaPerson] {
            names.map {
                MediaPerson(id: $0, name: $0, role: nil, imageURL: nil,
                            titleTmdbId: item.externalIDs?["tmdb"].flatMap(Int.init), titleIsMovie: isMovie)
            }
        }
        return MediaItemDetail(
            item: item, tagline: nil, genres: about?.genres ?? [], studios: [], cast: people(about?.cast ?? []),
            directors: people(about?.directors ?? []), writers: [], chapters: [], mediaSources: sources,
            trailerURL: about?.trailer.flatMap(Self.trailer), contentRating: item.contentRating,
            regionOfOrigin: about?.country, ratings: MediaRating.ordered([MediaRating(about?.rating, source: .tmdb)]),
            nextEpisode: next, collections: [], externalIDs: item.externalIDs ?? [:])
    }

    /// One file, never converted: a panel only serves it as it is.
    func source(_ file: XtreamFile, id: String, url: URL?) -> MediaSource {
        let video = file.height.map { height in
            VideoTrack(id: "0", codec: file.videoCodec ?? "", profile: nil, level: nil, width: file.width, height: height,
                       frameRate: nil, bitrate: file.bitrate, videoRange: .sdr, isDefault: true, scanType: nil,
                       aspectRatio: VideoTrack.aspectRatio(width: file.width, height: height))
        }
        return MediaSource(id: id, container: file.container, duration: file.duration ?? 0, bitrate: file.bitrate, fileSize: nil,
                           fileName: nil, videoResolution: nil, videoTracks: video.map { [$0] } ?? [], audioTracks: [],
                           subtitleTracks: [], streamKind: .directPlay, streamURL: url)
    }

    // MARK: Pieces

    static let unwatched = MediaUserState(isPlayed: false, viewOffset: 0, isFavorite: false, lastViewedAt: nil)

    private static func artwork(poster: String?, backdrop: String?) -> MediaArtwork {
        MediaArtwork(poster: url(poster), backdrop: url(backdrop), thumbnail: nil, logo: nil)
    }

    private static func url(_ address: String?) -> URL? { address.flatMap(URL.init(string:)) }

    /// A panel gives the video's id, or its whole address.
    private static func trailer(_ text: String) -> URL? {
        text.lowercased().hasPrefix("http") ? URL(string: text) : YouTubeTrailer.webURL(videoID: text)
    }
}
