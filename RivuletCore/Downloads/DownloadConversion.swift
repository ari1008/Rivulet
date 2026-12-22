// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// A smaller copy a server beside Plex makes before the download, named by the server's own ids.
nonisolated struct ServerConversion: Codable, Sendable, Equatable {
    /// The job, deleted once the file is here or no longer wanted.
    var jobID: String
    /// The job's one item, which carries the progress and the file.
    var itemID: String
    /// The converted file's tracks and subtitles are saved, so only its transfer is left.
    var isPrepared = false
}

/// Where a server's conversion stands.
nonisolated enum ConversionStatus: Sendable, Equatable {
    /// 0 to 100; nil while the server has not started it.
    case converting(progress: Double?)
    /// The converted file, with its own tracks; nil when the server does not describe it.
    case ready(MediaSource?)
    case failed
}

/// A provider whose server can convert a title for a download. Plex has its own queue
/// (`PlexDownloadQueue`), and Jellyfin has none, so only Emby is one today.
protocol DownloadConverting: MediaProvider {
    /// Asks for a copy of at most `kbps`, or takes over the one already asked for.
    /// Throws `unauthorized` when the server converts nothing for this account.
    func startConversion(of itemRef: MediaItemRef, kbps: Int) async throws -> ServerConversion
    /// Throws `notFound` when the server no longer has it.
    func conversionStatus(_ conversion: ServerConversion, of itemRef: MediaItemRef) async throws -> ConversionStatus
    /// The converted file as a ranged GET.
    func conversionSource(_ conversion: ServerConversion) -> DownloadSource
    /// Deletes the job and the server's converted copy, never the library's file.
    func removeConversion(jobID: String) async throws
}
