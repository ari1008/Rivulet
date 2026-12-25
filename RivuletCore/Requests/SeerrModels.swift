// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// What Seerr's API answers, reduced to what the app reads. Its ids are TMDB's.
nonisolated enum SeerrMediaType: String, Codable, Hashable, Sendable {
    case movie, tv
}

/// How far a title is on its way into the library (Seerr's `MediaStatus`).
nonisolated enum SeerrMediaStatus: Int, Sendable {
    case unknown = 1, pending, processing, partiallyAvailable, available, blocklisted, deleted
}

/// What became of one request (Seerr's `MediaRequestStatus`).
nonisolated enum SeerrRequestStatus: Int, Sendable {
    case pending = 1, approved, declined, failed, completed

    /// Seerr refuses a second request for the same title or season while one of these stands.
    var isActive: Bool { self == .pending || self == .approved || self == .failed }
}

/// Where a title or a request stands, as the app shows it.
nonisolated enum SeerrAvailability: Hashable, Sendable {
    case notRequested, waitingForApproval, processing, partiallyAvailable, available, declined, failed, blocked
}

nonisolated struct SeerrServerInfo: Decodable, Sendable {
    /// Seerr's `MediaServerType`.
    enum MediaServer: Int, Sendable { case plex = 1, jellyfin, emby }

    let initialized: Bool
    let applicationTitle: String?
    let mediaServerType: Int?
    let localLogin: Bool?
    let mediaServerLogin: Bool?

    var mediaServer: MediaServer? { mediaServerType.flatMap(MediaServer.init) }
}

nonisolated struct SeerrUser: Decodable, Hashable, Sendable {
    let id: Int
    let displayName: String?
    /// Seerr's `Permission` bits; absent where the server only names someone.
    var permissions: Int?

    /// ADMIN or MANAGE_REQUESTS.
    var canManageRequests: Bool { (permissions ?? 0) & (2 | 16) != 0 }
}

nonisolated struct SeerrMediaInfo: Decodable, Hashable, Sendable {
    struct Season: Decodable, Hashable, Sendable {
        let seasonNumber: Int
        let status: Int?
    }

    struct Request: Decodable, Hashable, Sendable {
        let status: Int?
        let is4k: Bool?
        let seasons: [Season]?

        var isActive: Bool { is4k != true && status.flatMap(SeerrRequestStatus.init)?.isActive == true }
    }

    let tmdbId: Int?
    let status: Int?
    let seasons: [Season]?
    let requests: [Request]?

    var mediaStatus: SeerrMediaStatus { status.flatMap(SeerrMediaStatus.init) ?? .unknown }

    /// A title removed from the library reads as never requested, unless it was asked for again.
    var availability: SeerrAvailability {
        switch mediaStatus {
        case .pending: .waitingForApproval
        case .processing: .processing
        case .partiallyAvailable: .partiallyAvailable
        case .available: .available
        case .blocklisted: .blocked
        case .unknown, .deleted: requests?.contains(where: \.isActive) == true ? .processing : .notRequested
        }
    }

    /// Seasons in the library, on their way, or in a request that still stands.
    var coveredSeasons: Set<Int> {
        let known = (seasons ?? []).filter {
            let status = $0.status.flatMap(SeerrMediaStatus.init) ?? .unknown
            return status != .unknown && status != .deleted
        }
        let requested = (requests ?? []).filter(\.isActive).flatMap { $0.seasons ?? [] }
        return Set((known + requested).map(\.seasonNumber))
    }
}

/// A movie or show from Seerr's search, its Discover lists or its title page.
nonisolated struct SeerrTitle: Decodable, Identifiable, Hashable, Sendable {
    struct ID: Hashable, Sendable {
        let type: SeerrMediaType
        let tmdbID: Int
    }

    struct Season: Decodable, Hashable, Identifiable, Sendable {
        let seasonNumber: Int
        let name: String?
        let episodeCount: Int?
        var id: Int { seasonNumber }
    }

    let id: ID
    let title: String
    let overview: String?
    let posterPath: String?
    let backdropPath: String?
    let releaseDate: String?
    let voteAverage: Double?
    /// Minutes; a title page only.
    let runtime: Int?
    let genres: [String]
    let seasons: [Season]
    let mediaInfo: SeerrMediaInfo?

    var year: String? { releaseDate.map { String($0.prefix(4)) }.flatMap { $0.isEmpty ? nil : $0 } }
    var availability: SeerrAvailability { mediaInfo?.availability ?? .notRequested }
    var posterURL: URL? { Self.image(posterPath, size: "w500") }
    var backdropURL: URL? { Self.image(backdropPath, size: "w1280") }

    private static func image(_ path: String?, size: String) -> URL? {
        path.flatMap { URL(string: "https://image.tmdb.org/t/p/\(size)\($0)") }
    }

    /// The seasons a request can still ask for. Specials stay out, as in Seerr's own "all".
    var requestableSeasons: [Season] {
        let covered = mediaInfo?.coveredSeasons ?? []
        return seasons.filter { $0.seasonNumber > 0 && !covered.contains($0.seasonNumber) }
    }

    var canRequest: Bool {
        guard availability != .blocked else { return false }
        return switch id.type {
        case .movie: availability == .notRequested
        case .tv: !requestableSeasons.isEmpty
        }
    }

    private enum Keys: String, CodingKey {
        case id, mediaType, title, name, overview, posterPath, backdropPath, releaseDate, firstAirDate
        case voteAverage, runtime, genres, seasons, mediaInfo
    }

    private struct Genre: Decodable { let name: String }

    /// A title known from elsewhere, until Seerr answers with the rest.
    init(id: ID, title: String, year: Int?) {
        self.id = id
        self.title = title
        releaseDate = year.map(String.init)
        (overview, posterPath, backdropPath, voteAverage, runtime, mediaInfo) = (nil, nil, nil, nil, nil, nil)
        (genres, seasons) = ([], [])
    }

    /// Lists say what each entry is; a title page does not, so its reader passes `type`.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        let type = try decoder.userInfo[.seerrMediaType] as? SeerrMediaType
            ?? values.decode(SeerrMediaType.self, forKey: .mediaType)
        id = ID(type: type, tmdbID: try values.decode(Int.self, forKey: .id))
        title = try values.decodeIfPresent(String.self, forKey: type == .movie ? .title : .name) ?? ""
        overview = try values.decodeIfPresent(String.self, forKey: .overview)
        posterPath = try values.decodeIfPresent(String.self, forKey: .posterPath)
        backdropPath = try values.decodeIfPresent(String.self, forKey: .backdropPath)
        releaseDate = try values.decodeIfPresent(String.self, forKey: type == .movie ? .releaseDate : .firstAirDate)
        voteAverage = try values.decodeIfPresent(Double.self, forKey: .voteAverage)
        runtime = try values.decodeIfPresent(Int.self, forKey: .runtime)
        genres = try values.decodeIfPresent([Genre].self, forKey: .genres)?.map(\.name) ?? []
        seasons = try values.decodeIfPresent([Season].self, forKey: .seasons) ?? []
        mediaInfo = try values.decodeIfPresent(SeerrMediaInfo.self, forKey: .mediaInfo)
    }
}

nonisolated extension CodingUserInfoKey {
    static let seerrMediaType = CodingUserInfoKey(rawValue: "seerrMediaType")!
}

/// A page of a list. People and collections, which search also returns, are left out.
nonisolated struct SeerrTitlePage: Decodable, Sendable {
    let page: Int
    let totalPages: Int
    let titles: [SeerrTitle]

    private struct Entry: Decodable {
        let title: SeerrTitle?
        init(from decoder: Decoder) throws { title = try? SeerrTitle(from: decoder) }
    }

    private enum Keys: String, CodingKey { case page, totalPages, results }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        page = try values.decodeIfPresent(Int.self, forKey: .page) ?? 1
        totalPages = try values.decodeIfPresent(Int.self, forKey: .totalPages) ?? 1
        titles = try values.decode([Entry].self, forKey: .results).compactMap(\.title)
    }
}

/// One request. It names its title by id only: `SeerrClient.title` has the rest.
nonisolated struct SeerrRequest: Decodable, Identifiable, Hashable, Sendable {
    struct Media: Decodable, Hashable, Sendable {
        let tmdbId: Int
        let status: Int?
    }

    struct Season: Decodable, Hashable, Sendable { let seasonNumber: Int }

    let id: Int
    let status: Int
    let type: SeerrMediaType
    let media: Media
    let seasons: [Season]?
    let createdAt: String?
    var requestedBy: SeerrUser?

    var titleID: SeerrTitle.ID { .init(type: type, tmdbID: media.tmdbId) }
    var seasonNumbers: [Int] { (seasons ?? []).map(\.seasonNumber).sorted() }

    /// The request's own answer first, then how far its title has come.
    var availability: SeerrAvailability {
        switch SeerrRequestStatus(rawValue: status) {
        case .pending: return .waitingForApproval
        case .declined: return .declined
        case .failed: return .failed
        case .completed: return .available
        case .approved, nil: break
        }
        return switch media.status.flatMap(SeerrMediaStatus.init) {
        case .available: .available
        case .partiallyAvailable: .partiallyAvailable
        default: .processing
        }
    }

    /// Only an unanswered request can be taken back by the person who made it.
    var canCancel: Bool { SeerrRequestStatus(rawValue: status) == .pending }
}

nonisolated struct SeerrRequestPage: Decodable, Sendable {
    let results: [SeerrRequest]
}
