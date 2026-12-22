// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Something the app can hand to a Chromecast: a library title or a channel.
@MainActor
protocol IOSCastSource: AnyObject {
    var nowPlayingItem: IOSNowPlaying.Item { get }
    /// Set by `IOSCastController`; called when `nowPlayingItem` changes.
    var onItemChange: (() -> Void)? { get set }
    /// The server's length, for a TV that does not say.
    var duration: TimeInterval { get }

    var audioTracks: [AetherPlayer.Track] { get }
    var selectedAudioID: Int? { get }
    var subtitleTracks: [AetherPlayer.Track] { get }
    var selectedSubtitleID: Int? { get }
    func selectAudio(_ id: Int)
    func selectSubtitle(_ id: Int?)

    /// The stream to play from `time`, or from where the source starts. Called again after a track change.
    func open(at time: TimeInterval?) async throws -> IOSCastStream
    /// The TV has taken the stream, so what `open` left behind can go.
    func didLoad()
    func transportChanged(_ transport: PlaybackTimeline.Transport)
    func tick(_ time: TimeInterval)
    /// Final reports for what is playing now.
    func finish(at time: TimeInterval)

    /// What follows by itself, if anything. Nil on a channel.
    var next: (any IOSCastSource)? { get async }
    /// The same thing for this device's own player, at `time`.
    func localSession(at time: TimeInterval) async throws -> any IOSPlaybackSession
}

struct IOSCastStream {
    var url: URL
    var headers: [String: String]
    var startTime: TimeInterval?
    /// The TV can't read the stream from its server, so this device passes it on.
    var needsRelay = false
}
