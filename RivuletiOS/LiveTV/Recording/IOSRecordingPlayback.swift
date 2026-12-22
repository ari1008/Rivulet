// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import SwiftUI

/// A file recorded on this device, on the iOS player.
@MainActor
final class IOSRecordingPlayback: ObservableObject, IOSPlaybackSession {
    let player = AetherPlayer()
    let recording: DeviceRecording
    var onItemChange: (() -> Void)?
    private let file: URL
    private var loadTask: Task<Void, Never>?

    init(recording: DeviceRecording, file: URL) {
        self.recording = recording
        self.file = file
    }

    var nowPlayingItem: IOSNowPlaying.Item {
        IOSNowPlaying.Item(title: recording.title, subtitle: recording.channelName, artworkURL: nil, isLive: false)
    }

    func begin() async {
        load()
        await loadTask?.value
    }

    func end() { loadTask?.cancel() }

    func load() {
        loadTask?.cancel()
        // A failure shows through the player's own state.
        loadTask = Task { try? await player.load(url: file) }
    }

    func screen(_ controller: IOSPlaybackController) -> AnyView {
        AnyView(IOSRecordingPlayerScreen(session: self, player: player, controller: controller))
    }
}

private struct IOSRecordingPlayerScreen: View {
    let session: IOSRecordingPlayback
    @ObservedObject var player: AetherPlayer
    @ObservedObject var controller: IOSPlaybackController

    var body: some View {
        IOSPlayerChrome(
            title: session.recording.title,
            subtitle: session.recording.channelName,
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
                retry: session.load,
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
