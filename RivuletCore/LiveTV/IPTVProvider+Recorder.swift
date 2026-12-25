// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

//
//  IPTVProvider+Recorder.swift
//  Rivulet
//
//  Dispatcharr recording the channels of another source, an Xtream subscription both know. The names can differ and
//  repeat, so the join is the subscription's own id for the stream, which the two of them keep.
//

import Foundation

extension UnifiedChannel {
    /// The subscription's id for this channel's stream: from the Xtream channel key, or the address in a playlist.
    var xtreamStreamId: Int? {
        switch sourceType {
        case .xtream:
            let prefix = UnifiedChannel.makeId(sourceType: sourceType, sourceId: sourceId, channelId: "xc")
            guard id.hasPrefix(prefix) else { return nil }
            // A channel listed twice ends in "#1".
            return Int(id.dropFirst(prefix.count).prefix { $0 != "#" })
        case .genericM3U:
            return streamURL.flatMap(XtreamService.streamId(in:))
        case .plex, .dispatcharr, .jellyfin, .emby, .tvheadend:
            return nil
        }
    }
}

extension XtreamService {
    /// The id in `/live/<user>/<password>/<id>.<ext>`, or the same without `live`.
    nonisolated static func streamId(in url: URL) -> Int? {
        var parts = url.pathComponents.filter { $0 != "/" }
        if parts.count == 4, parts[0] == "live" { parts.removeFirst() }
        guard parts.count == 3 else { return nil }
        return Int((parts[2] as NSString).deletingPathExtension)
    }
}

extension IPTVProvider {

    /// What a recording's channel is, read from the stream it holds.
    struct RecordedStream: Sendable {
        let name: String?
        let providerId: Int?
    }

    /// The Dispatcharr channel that holds `channel`'s stream. Without one yet, it is made when `creating`, else nil.
    func recorderChannel(for channel: UnifiedChannel, creating: Bool,
                         using service: DispatcharrService) async throws -> DispatcharrChannelSummary? {
        if let known = recorderChannels[channel.id] { return known }
        let stream = try await recorderStream(for: channel, using: service)
        var found = try await service.findChannels(named: stream.name ?? channel.providerName)
            .first { $0.streams?.contains(stream.id) == true }
        if found == nil, creating { found = try await service.createChannel(fromStream: stream.id) }
        recorderChannels[channel.id] = found
        return found
    }

    private func recorderStream(for channel: UnifiedChannel,
                                using service: DispatcharrService) async throws -> DispatcharrSourceStream {
        guard let id = channel.xtreamStreamId else { throw DispatcharrDVRError.streamNotFound }
        let name = channel.providerName
        if let stream = DispatcharrSourceStream.best(try await service.findStreams(by: "name", name), id: id, name: name) {
            return stream
        }
        // Renamed on one side since: the guide id rarely is.
        if let tvgId = channel.tvgId, !tvgId.isEmpty,
           let stream = DispatcharrSourceStream.best(try await service.findStreams(by: "tvg_id", tvgId), id: id, name: name) {
            return stream
        }
        throw DispatcharrDVRError.streamNotFound
    }

    /// The streams behind Dispatcharr channels, asked once each. A channel that can't be read is left out.
    func recordedStreams(ofChannels ids: [Int], using service: DispatcharrService) async -> [Int: RecordedStream] {
        for id in Set(ids) where recordedStreams[id] == nil {
            do {
                guard let stream = try await service.fetchStreams(ofChannel: id).first else { continue }
                recordedStreams[id] = RecordedStream(name: stream.name, providerId: stream.providerId)
            } catch DispatcharrDVRError.unreachable {
                break
            } catch {}
        }
        return recordedStreams
    }
}
