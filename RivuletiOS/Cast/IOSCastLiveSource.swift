// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// A Live TV channel on a Chromecast. Always passed on by this device: a provider's stream is seldom
/// in a form the TV opens by itself.
@MainActor
final class IOSCastLiveSource: IOSCastSource {
    let channel: UnifiedChannel
    var onItemChange: (() -> Void)?

    private let store = LiveTVDataStore.shared
    private let keepalive = PlexLiveTimelineKeepalive()
    private var watchTask: Task<Void, Never>?
    private var shownProgrammeID: String?

    init(channel: UnifiedChannel) {
        self.channel = channel
    }

    var programme: UnifiedProgram? { store.getCurrentProgram(for: channel) }

    var nowPlayingItem: IOSNowPlaying.Item {
        let programme = programme
        return IOSNowPlaying.Item(
            title: programme?.displayTitle ?? channel.name,
            subtitle: programme == nil ? nil : channel.name,
            artworkURL: channel.logoURL,
            isLive: true
        )
    }

    var duration: TimeInterval { 0 }
    var audioTracks: [AetherPlayer.Track] { [] }
    var selectedAudioID: Int? { nil }
    var subtitleTracks: [AetherPlayer.Track] { [] }
    var selectedSubtitleID: Int? { nil }
    func selectAudio(_ id: Int) {}
    func selectSubtitle(_ id: Int?) {}

    func open(at time: TimeInterval?) async throws -> IOSCastStream {
        if !channel.sourceType.followsServer { await SubscriptionLine.shared.take(for: self) }
        guard let url = try await store.resolveStreamURL(for: channel) else { throw CastError.cannotPlay }
        // A tune that finished after a stop still holds the tuner.
        guard !Task.isCancelled else {
            PlexLiveTimelineKeepalive.release(url)
            throw CancellationError()
        }
        keepalive.start(url: url)
        watchTask?.cancel()
        watchTask = store.beganWatching(channel)
        shownProgrammeID = programme?.id
        return IOSCastStream(url: url, headers: LiveTVClientIdentity.streamHeaders(for: channel), needsRelay: true)
    }

    func didLoad() {}
    func transportChanged(_ transport: PlaybackTimeline.Transport) {}

    /// Now Playing follows the programme across its boundaries.
    func tick(_ time: TimeInterval) {
        let id = programme?.id
        guard id != shownProgrammeID else { return }
        shownProgrammeID = id
        onItemChange?()
    }

    func finish(at time: TimeInterval) {
        watchTask?.cancel()
        keepalive.stop()
        SubscriptionLine.shared.release(self)
    }

    var next: (any IOSCastSource)? { nil }

    func localSession(at time: TimeInterval) async throws -> any IOSPlaybackSession {
        IOSLivePlayback(channel: channel)
    }
}
