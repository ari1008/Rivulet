// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Smaller downloads through Emby's own conversion jobs (`Sync/...`), the ones its apps use. The
/// server needs Emby Premiere: without it a job may be refused, or stay queued.
///
/// The order: declare this device as one that takes downloads, create a job for the item, wait for
/// `ReadyToTransfer`, fetch `Sync/JobItems/{id}/File`, then delete the job.
extension EmbyProvider: DownloadConverting {
    func startConversion(of itemRef: MediaItemRef, kbps: Int) async throws -> ServerConversion {
        try await client.post("Sessions/Capabilities/Full", body: EmbyDownloadCapabilities.device)
        if let known = try await jobItems().first(where: { $0.itemId?.value == itemRef.itemID && $0.isOpen }),
           let conversion = known.conversion {
            return conversion
        }
        let options: EmbySyncOptions = try await client.get("Sync/Options", [
            URLQueryItem(name: "UserId", value: userID),
            URLQueryItem(name: "ItemIds", value: itemRef.itemID),
            URLQueryItem(name: "TargetId", value: client.deviceID),
        ])
        guard let quality = options.conversionQuality else { throw MediaProviderError.unauthorized }
        let created: EmbySyncJobCreation = try await client.post("Sync/Jobs", body: EmbySyncJobRequest(
            userId: userID, targetId: client.deviceID, itemIds: [itemRef.itemID], quality: quality, bitrate: kbps * 1000))
        // Some servers fill the job's items in after they answer.
        var item = created.jobItems?.first
        if item == nil, let jobID = created.job?.id { item = try await jobItems().first { $0.jobId == jobID } }
        guard let conversion = item?.conversion else { throw MediaProviderError.notFound }
        return conversion
    }

    func conversionStatus(_ conversion: ServerConversion, of itemRef: MediaItemRef) async throws -> ConversionStatus {
        guard let item = try await jobItems().first(where: { $0.id?.value == conversion.itemID }) else {
            throw MediaProviderError.notFound
        }
        switch item.status {
        case "Failed", "Cancelled": return .failed
        // A transfer that was cut short leaves the item Transferring, and the file is still there.
        case "ReadyToTransfer", "Transferring", "Synced": return .ready(convertedSource(item, itemID: itemRef.itemID))
        case "Converting": return .converting(progress: item.progress)
        default: return .converting(progress: nil)
        }
    }

    func conversionSource(_ conversion: ServerConversion) -> DownloadSource {
        DownloadSource(url: client.authenticatedURL("Sync/JobItems/\(conversion.itemID)/File"), headers: [:])
    }

    func removeConversion(jobID: String) async throws {
        try await client.delete("Sync/Jobs/\(jobID)")
    }

    private func jobItems() async throws -> [EmbySyncJobItem] {
        let found: EmbySyncJobItems = try await client.get(
            "Sync/JobItems", [URLQueryItem(name: "TargetId", value: client.deviceID)])
        return found.items ?? []
    }

    /// The converted file's tracks. Its subtitles are separate files, matched to their tracks by index.
    private func convertedSource(_ item: EmbySyncJobItem, itemID: String) -> MediaSource? {
        guard let file = item.mediaSource,
              var source = EmbyMediaMapper.mediaSource(file, itemID: itemID, playSessionID: nil, baseURL: baseURL, token: nil),
              let jobItemID = item.id?.value else { return nil }
        let files = (item.additionalFiles ?? []).filter { $0.type == "Subtitles" }
        source.subtitleTracks = source.subtitleTracks.compactMap { track -> SubtitleTrack? in
            guard !track.isEmbedded else { return track }
            guard let name = files.first(where: { $0.index == track.index })?.name else { return nil }
            var track = track
            track.externalURL = client.authenticatedURL(
                "Sync/JobItems/\(jobItemID)/AdditionalFiles", [URLQueryItem(name: "Name", value: name)])
            return track
        }
        return source
    }
}

// MARK: - Bodies and answers

/// `POST Sessions/Capabilities/Full`: this device takes downloads, and what a converted file must be.
nonisolated struct EmbyDownloadCapabilities: Encodable, Sendable {
    let supportsSync: Bool
    let playableMediaTypes: [String]
    let deviceProfile: EmbyPlaybackInfoRequest.Profile

    /// Any file plays, so only the asked bitrate makes the server convert: H.264 and AAC in an MP4,
    /// with the text subtitles beside it.
    static let device = Self(
        supportsSync: true,
        playableMediaTypes: ["Video", "Audio"],
        deviceProfile: .init(
            maxStreamingBitrate: 400_000_000,
            directPlayProfiles: [.init(type: "Video"), .init(type: "Audio")],
            transcodingProfiles: [.init(
                container: "mp4", type: "Video", videoCodec: "h264", audioCodec: "aac", protocol: "http",
                context: "Static", maxAudioChannels: "6", breakOnNonKeyFrames: false)],
            subtitleProfiles: [.init(format: "srt", method: "External")]
        )
    )
}

nonisolated struct EmbySyncOptions: Decodable, Sendable {
    let qualityOptions: [Quality]?

    nonisolated struct Quality: Decodable, Sendable {
        let id: String?
        let isOriginalQuality: Bool?
        let isDefault: Bool?
    }

    /// The choice that converts to a bitrate of ours: "custom", else any that converts. Nil when the
    /// account may only take original files.
    var conversionQuality: String? {
        let converting = (qualityOptions ?? []).filter { $0.isOriginalQuality != true && $0.id != nil && $0.id != "original" }
        return (converting.first { $0.id == "custom" } ?? converting.first { $0.isDefault == true } ?? converting.first)?.id
    }
}

nonisolated struct EmbySyncJobRequest: Encodable, Sendable {
    let userId: String
    let targetId: String
    let itemIds: [String]
    let quality: String
    let bitrate: Int
}

nonisolated struct EmbySyncJobCreation: Decodable, Sendable {
    let job: Job?
    let jobItems: [EmbySyncJobItem]?

    nonisolated struct Job: Decodable, Sendable { let id: EmbyID? }
}

nonisolated struct EmbySyncJobItems: Decodable, Sendable {
    let items: [EmbySyncJobItem]?
}

nonisolated struct EmbySyncJobItem: Decodable, Sendable {
    let id: EmbyID?
    let jobId: EmbyID?
    let itemId: EmbyID?
    let status: String?
    let progress: Double?
    let mediaSource: EmbyMediaSource?
    let additionalFiles: [File]?

    nonisolated struct File: Decodable, Sendable {
        let type: String?
        let name: String?
        let index: Int?
    }

    /// Still worth waiting for, or already waiting for us.
    var isOpen: Bool { ["Queued", "Converting", "ReadyToTransfer", "Transferring"].contains(status ?? "") }

    var conversion: ServerConversion? {
        guard let id, let jobId else { return nil }
        return ServerConversion(jobID: jobId.value, itemID: id.value)
    }
}
