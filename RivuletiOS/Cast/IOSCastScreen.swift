// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The remote control for a Chromecast: the player's own controls, without a picture.
struct IOSCastScreen: View {
    @ObservedObject var cast: IOSCastController
    @ObservedObject var controller: IOSPlaybackController
    @State private var showsChannels = false
    @State private var sheetCount = 0

    var body: some View {
        if let device = cast.device, let source = cast.source {
            // The TV reports changes only, so the clock is drawn from the last one.
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                chrome(device, source)
            }
            .sheet(isPresented: $showsChannels) {
                if let channel = (cast.source as? IOSCastLiveSource)?.channel {
                    IOSLiveChannelPicker(playing: [channel.id]) { cast.play(IOSCastLiveSource(channel: $0)) }
                        .coversPlayer($sheetCount)
                }
            }
        }
    }

    private func chrome(_ device: CastDevice, _ source: any IOSCastSource) -> some View {
        let item = source.nowPlayingItem
        return IOSPlayerChrome(
            title: item.title,
            subtitle: item.subtitle,
            isPlaying: cast.isPlaying,
            isBusy: cast.isBusy,
            timeline: timeline(source),
            audioTracks: source.audioTracks,
            selectedAudioID: source.selectedAudioID,
            subtitleTracks: source.subtitleTracks,
            selectedSubtitleID: source.selectedSubtitleID,
            failure: failure,
            isMuted: cast.volume?.isMuted == true,
            actions: IOSPlayerChromeActions(
                close: controller.close,
                playPause: cast.playPause,
                skip: cast.skip(by:),
                seek: cast.seek(to:),
                selectAudio: cast.selectAudio,
                selectSubtitle: cast.selectSubtitle,
                toggleMute: cast.toggleMute,
                retry: cast.retry,
                swipeDown: controller.dismissGesture
            ),
            isCovered: sheetCount > 0,
            screen: .receiver(name: device.name),
            showsAirPlay: false
        ) { _ in
            Color.black
        } trailing: {
            if source is IOSCastLiveSource {
                button("Channels", systemImage: "list.bullet") { showsChannels = true }
            }
            if cast.next != nil {
                button("Next Episode", systemImage: "forward.end.fill", action: cast.playNext)
            }
            if let volume = cast.volume, volume.canChange {
                IOSCastVolumeSlider(level: volume.level, set: cast.setVolume)
            }
        }
    }

    private func timeline(_ source: any IOSCastSource) -> IOSPlayerTimeline {
        guard let live = source as? IOSCastLiveSource else {
            return .vod(position: cast.position, duration: cast.duration)
        }
        return .live(range: nil, position: 0, edge: 0, isAtEdge: true,
                     programme: live.programme.map { $0.startTime...max($0.startTime, $0.endTime) })
    }

    private var failure: IOSPlayerFailure? {
        guard case .failed(let message) = cast.phase else { return nil }
        return IOSPlayerFailure(message: message, canRetry: true)
    }

    private func button(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .accessibilityLabel(title)
    }
}

/// The TV's volume. The finger leads while it drags; the TV's answers lag behind.
private struct IOSCastVolumeSlider: View {
    let level: Double
    let set: (Double) -> Void
    @State private var dragged: Double?
    @State private var sent: Double?

    var body: some View {
        Slider(
            value: Binding(get: { dragged ?? level }, set: { value in
                dragged = value
                // A drag gives dozens of values a second; the TV needs a few.
                guard abs(value - (sent ?? level)) >= 0.03 else { return }
                sent = value
                set(value)
            }),
            in: 0...1
        ) {
            Text("Volume")
        } minimumValueLabel: {
            Image(systemName: "speaker.fill").accessibilityHidden(true)
        } maximumValueLabel: {
            Image(systemName: "speaker.wave.3.fill").accessibilityHidden(true)
        } onEditingChanged: { editing in
            guard !editing, let last = dragged else { return }
            set(last)
            dragged = nil
            sent = nil
        }
        .font(.footnote)
        .padding(.horizontal, 14)
        .frame(maxWidth: 220, minHeight: 44)
        .glassEffect(.regular, in: .capsule)
    }
}
