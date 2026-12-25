// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import SwiftUI

/// One plain video on the iOS player: a recording on this device or on the server that made it, or a replay from a
/// channel's archive.
@MainActor
final class IOSVideoPlayback: ObservableObject, IOSPlaybackSession {
    let player = AetherPlayer()
    let title: String
    let subtitle: String
    var onItemChange: (() -> Void)?
    private let source: Source
    private var loadTask: Task<Void, Never>?
    private var seen: AnyCancellable?
    /// How much of a video makes it seen: a match's programme goes on a while after the match.
    private static let seenShare = 0.85

    private enum Source {
        case file(URL)
        case remote(URLRequest)
        case replay(ChannelReplay)
    }

    init(title: String, subtitle: String, file: URL) {
        self.title = title
        self.subtitle = subtitle
        source = .file(file)
    }

    /// A finished file on a server. It takes no stream of the subscription.
    init(title: String, subtitle: String, request: URLRequest) {
        self.title = title
        self.subtitle = subtitle
        source = .remote(request)
    }

    init(_ replay: ChannelReplay, onSeen: (() -> Void)? = nil) {
        title = replay.title
        subtitle = replay.channel.name
        source = .replay(replay)
        guard let onSeen else { return }
        seen = player.$currentTime
            .first { [player] in player.duration > 0 && $0 >= player.duration * Self.seenShare }
            .sink { _ in onSeen() }
    }

    var nowPlayingItem: IOSNowPlaying.Item {
        IOSNowPlaying.Item(title: title, subtitle: subtitle, artworkURL: nil, isLive: false)
    }

    func begin() async {
        // A failure shows through the player's own state.
        loadTask = Task {
            switch source {
            case .file(let url): try? await player.load(url: url)
            case .remote(let request):
                guard let url = request.url else { return }
                try? await player.load(url: url, headers: request.allHTTPHeaderFields)
            case .replay(let replay):
                await SubscriptionLine.shared.take(for: self)
                if !Task.isCancelled { try? await player.load(replay) }
            }
        }
        await loadTask?.value
    }

    func end() {
        loadTask?.cancel()
        SubscriptionLine.shared.release(self)
    }

    func retry() {
        loadTask?.cancel()
        loadTask = Task { await player.retry() }
    }

    func screen(_ controller: IOSPlaybackController) -> AnyView {
        AnyView(IOSVideoPlayerScreen(session: self, player: player, controller: controller))
    }
}

private struct IOSVideoPlayerScreen: View {
    let session: IOSVideoPlayback
    @ObservedObject var player: AetherPlayer
    @ObservedObject var controller: IOSPlaybackController

    var body: some View {
        IOSPlayerChrome(
            title: session.title,
            subtitle: session.subtitle,
            isPlaying: player.state == .playing,
            isBusy: player.state == .idle || player.state == .loading || player.isBuffering,
            timeline: .vod(position: player.pendingSeekTarget ?? player.currentTime, duration: player.duration),
            rate: player.rate,
            audioTracks: player.audioTracks,
            selectedAudioID: player.currentAudioTrackId,
            subtitleTracks: player.subtitleTracks,
            selectedSubtitleID: player.currentSubtitleTrackId,
            failure: failure,
            isMuted: player.isMuted,
            canPictureInPicture: controller.isPictureInPicturePossible,
            actions: IOSPlayerChromeActions(
                close: controller.close,
                playPause: player.togglePlayPause,
                skip: { seconds in Task { await player.skip(by: seconds) } },
                seek: { time in Task { await player.seek(to: time) } },
                setRate: player.setRate,
                selectAudio: player.selectAudioTrack,
                selectSubtitle: player.selectSubtitleTrack,
                stepAudioDelay: player.stepAudioDelay,
                pictureInPicture: controller.startPictureInPicture,
                toggleMute: { player.setMuted(!player.isMuted) },
                setFillsScreen: { player.fillsScreen = $0 },
                retry: session.retry,
                swipeDown: controller.dismissGesture
            )
        ) { osdTop in
            ZStack {
                IOSPlayerSurface(surface: controller.surface)
                IOSAetherSubtitleOverlay(
                    cues: player.subtitleCues.filter { $0.startTime <= player.sourceTime && $0.endTime >= player.sourceTime },
                    nativeCues: player.nativeSubtitleCues,
                    style: CaptionAppearance.current(),
                    osdTop: osdTop,
                    videoSize: player.videoSize,
                    fillsScreen: player.fillsScreen
                )
            }
        } trailing: {}
    }

    private var failure: IOSPlayerFailure? {
        guard case .failed(let message) = player.state else { return nil }
        return IOSPlayerFailure(message: message, canRetry: player.canRetry)
    }
}
