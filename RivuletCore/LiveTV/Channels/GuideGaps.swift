// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Listings for channels their own source left empty, taken from what is already loaded.
nonisolated enum GuideGaps {
    /// Playlist channels with no listings. A server's own channels are left alone: Plex, Jellyfin
    /// and Emby match programmes to channels themselves, and recording relies on it.
    static func channelsWithoutGuide(_ channels: [UnifiedChannel],
                                     in guide: [String: [UnifiedProgram]]) -> [UnifiedChannel] {
        channels.filter { !$0.sourceType.followsServer && guide[$0.id]?.isEmpty != false }
    }

    /// `guide` with each empty channel given the listings of the same station elsewhere in the
    /// lineup: "FR: TF1 4K" with no guide id shows what "FR: TF1 HD" has.
    static func sharingBetweenSameStations(_ guide: [String: [UnifiedProgram]],
                                           channels: [UnifiedChannel]) -> [String: [UnifiedProgram]] {
        let empty = channelsWithoutGuide(channels, in: guide).map { ($0, ChannelName($0.name)) }
        guard !empty.isEmpty else { return guide }
        let wanted = Set(empty.map(\.1.station))

        var donors: [String: [(country: String?, channelId: String)]] = [:]
        for channel in channels where guide[channel.id]?.isEmpty == false {
            let name = ChannelName(channel.name)
            guard wanted.contains(name.station), !name.station.isEmpty else { continue }
            donors[name.station, default: []].append((name.country, channel.id))
        }

        var filled = guide
        for (channel, name) in empty {
            // Same country only: beIN Sports 1 in France and in Turkey are two stations.
            guard let donor = donors[name.station]?.first(where: { $0.country == name.country }) else { continue }
            filled[channel.id] = guide[donor.channelId]?.map { $0.moved(to: channel.id) }
        }
        return filled
    }
}

extension UnifiedProgram {
    /// This airing on another channel. The source's own id stays behind: it schedules recordings there.
    nonisolated func moved(to channelId: String) -> UnifiedProgram {
        UnifiedProgram(
            id: "\(channelId):\(Int(startTime.timeIntervalSince1970))", channelId: channelId,
            title: title, subtitle: subtitle, description: description, startTime: startTime, endTime: endTime,
            category: category, iconURL: iconURL, posterURL: posterURL, landscapeURL: landscapeURL,
            episodeNumber: episodeNumber, isNew: isNew, sourceGuid: nil, year: year,
            contentRating: contentRating, isMovie: isMovie, isLive: isLive)
    }
}
