// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// What the online sources are asked for: the playing title, its file, and the languages wanted.
nonisolated struct SubtitleQuery: Equatable, Sendable {
    /// The movie's, or the show's for an episode. `title.episode` holds the episode and its own ids.
    var title: TrackedTitle
    /// The playing file's name, which says what release it is.
    var fileName: String?
    /// OpenSubtitles' fingerprint of the file. A subtitle made for the same file is in sync.
    var fileHash: String?
    var framesPerSecond: Double?
    /// ISO 639-1, the preferred one first.
    var languages: [String]
    /// The person reads subtitles for the deaf and hard of hearing.
    var prefersHearingImpaired = false

    var episode: (season: Int, number: Int)? { title.episode.map { ($0.season, $0.number) } }
}

extension SubtitleQuery {
    /// Everything known about what `request` plays. Nil for what no source knows (a home video).
    static func make(for request: PlexPlaybackRequest, languages: [String], prefersHearingImpaired: Bool) async -> SubtitleQuery? {
        guard let title = TrackedTitle(request.item) else { return nil }
        async let identified = identified(title, in: request)
        async let hash = MovieHash.of(request)
        let media = request.item.Media?.first
        let video = media?.Part?.first?.Stream?.first { $0.streamType == 1 }
        return await SubtitleQuery(
            title: identified,
            fileName: media?.Part?.first?.file.map { ($0 as NSString).lastPathComponent },
            fileHash: hash,
            framesPerSecond: video?.frameRate,
            languages: languages,
            prefersHearingImpaired: prefersHearingImpaired)
    }

    /// The title and file names alone, which need no server: enough to choose inside a pack.
    static func named(_ request: PlexPlaybackRequest) -> SubtitleQuery? {
        TrackedTitle(request.item).map {
            SubtitleQuery(title: $0, fileName: request.item.Media?.first?.Part?.first?.file.map { ($0 as NSString).lastPathComponent },
                          languages: [])
        }
    }

    /// An episode as the server lists it often lacks its show's ids, which most sources search by.
    private static func identified(_ title: TrackedTitle, in request: PlexPlaybackRequest) async -> TrackedTitle {
        guard title.episode != nil, title.ids.isEmpty else { return title }
        if let playback = request.providerPlayback {
            return await PlaybackScrobbler.identified(title, playback) ?? title
        }
        guard !request.serverURL.isEmpty, let show = request.item.grandparentRatingKey,
              let detail = try? await PlexNetworkManager.shared.getFullMetadata(
                serverURL: request.serverURL, authToken: request.token, ratingKey: show) else { return title }
        var found = title
        found.ids = TrackedTitle.IDs(plex: (detail.Guid ?? []).compactMap(\.id))
        return found
    }
}
