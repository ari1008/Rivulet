// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// A server's transcode address made fit for a Cast device, which reads H.264 with AAC in HLS on every
/// model, and can send no headers: whatever the server needs has to be in the address.
nonisolated enum CastStreamURL {
    static func make(_ url: URL, headers: [String: String], token: String) -> URL {
        url.path.contains("/video/:/transcode/universal/") ? plex(url, headers: headers, token: token) : emby(url)
    }

    /// Jellyfin and Emby: the token is already in the address. Copying HEVC or Dolby audio is what an
    /// older Chromecast would choke on, so the only targets left are H.264 and stereo AAC.
    private static func emby(_ url: URL) -> URL {
        replacing(in: url, [
            "VideoCodec": "h264",
            "AudioCodec": "aac",
            "MaxAudioChannels": "2",
            "TranscodingMaxAudioChannels": "2",
            "SegmentContainer": "ts",
        ])
    }

    /// Plex reads the client's identity from the query as well as from headers. The app's own profile
    /// asks for fragmented MP4 and HEVC, so it is left out.
    private static func plex(_ url: URL, headers: [String: String], token: String) -> URL {
        var values = headers.filter { $0.key.hasPrefix("X-Plex-") && !$0.key.contains("Client-Profile") }
        values["X-Plex-Token"] = token
        values.merge([
            "container": "mpegts",
            "segmentFormat": "mpegts",
            "segmentContainer": "mpegts",
            "videoCodec": "h264",
            "audioCodec": "aac",
            "audioChannels": "2",
            "directStreamAudio": "0",
            "subtitles": "burn",
            "X-Plex-Client-Profile-Name": "Generic",
        ]) { $1 }
        return replacing(in: url, values, removing: ["X-Plex-Client-Profile-Extra", "advancedSubtitles"])
    }

    /// Sets query values, whatever case the server wrote their names in.
    private static func replacing(in url: URL, _ values: [String: String], removing removed: [String] = []) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        let gone = Set((Array(values.keys) + removed).map { $0.lowercased() })
        var items = (components.queryItems ?? []).filter { !gone.contains($0.name.lowercased()) }
        items += values.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        components.queryItems = items
        // `+` is a space to some query parsers, so a literal one must be escaped.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url ?? url
    }
}
