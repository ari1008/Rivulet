// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

struct IOSLivePlayerScreen: View {
    @ObservedObject var session: IOSLivePlayback
    @ObservedObject var player: AetherPlayer
    @ObservedObject var controller: IOSPlaybackController
    @ObservedObject private var store = LiveTVDataStore.shared
    @StateObject private var recorder = LiveRecorder()
    @State private var captionStyle = CaptionAppearance.current()
    @State private var showsChannels = false
    @State private var showsVariants = false
    @State private var recordingDraft: IOSRecordingDraft?
    @State private var info: LiveProgrammeSelection?
    @State private var sheetCount = 0

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let programme = programme(at: context.date)
            IOSPlayerChrome(
                title: programme?.displayTitle ?? session.channel.name,
                subtitle: session.channel.numberAndName,
                isPlaying: player.state == .playing,
                isBusy: session.notice == nil && (player.state == .idle || player.state == .loading || player.isBuffering),
                timeline: .live(
                    range: player.liveWindow.seekableRange,
                    position: session.stagedSkipTarget ?? player.pendingSeekTarget ?? player.liveWindow.playhead,
                    edge: player.liveWindow.edgeTime,
                    isAtEdge: player.liveWindow.isAtLiveEdge && session.liveLag == 0,
                    programme: programme.map { $0.startTime...$0.endTime }
                ),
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
                    skip: session.skip(by:),
                    seek: session.seek(to:),
                    goLive: session.goLive,
                    selectAudio: player.selectAudioTrack,
                    selectSubtitle: player.selectSubtitleTrack,
                    stepAudioDelay: player.stepAudioDelay,
                    pictureInPicture: controller.startPictureInPicture,
                    toggleMute: { player.setMuted(!player.isMuted) },
                    setFillsScreen: { player.fillsScreen = $0 },
                    retry: session.retry,
                    showPictureOnReceiver: player.showPictureOnReceiver,
                    swipeDown: controller.dismissGesture,
                    changeChannel: session.changeChannel(forward:)
                ),
                liveScrub: liveScrub(now: context.date.addingTimeInterval(-session.liveLag)),
                isCovered: sheetCount > 0,
                screen: player.screen
            ) { osdTop in
                ZStack {
                    IOSPlayerSurface(surface: controller.surface)
                    IOSAetherSubtitleOverlay(
                        cues: player.subtitleCues.filter { $0.startTime <= player.sourceTime && $0.endTime >= player.sourceTime },
                        nativeCues: player.nativeSubtitleCues,
                        style: captionStyle,
                        osdTop: osdTop,
                        videoSize: player.videoSize,
                        fillsScreen: player.fillsScreen
                    )
                }
            } heading: {
                IOSLivePlayerHeading(station: Station(session.channel), programme: programme) { showInfo(programme) }
            } trailing: {
                recordButton(programme: programme)
                menu(programme: programme)
            } footer: { keepControls in
                IOSChannelStrip(stations: session.strip, selection: session.stripSelection,
                                select: session.switchChannel(to:), keepControls: keepControls)
                    .equatable()
            }
        }
        .sheet(isPresented: $showsChannels) {
            IOSLiveChannelPicker(playing: [session.channel.id]) { session.switchChannel(to: $0) }
                .coversPlayer($sheetCount)
        }
        .sheet(isPresented: $showsVariants) {
            IOSLiveQualityPicker(variants: session.copies, current: session.channel) { session.switchChannel(to: $0) }
                .coversPlayer($sheetCount)
        }
        .sheet(item: $info) { selection in
            IOSLiveProgrammeSheet(selection: selection, onWatch: nil)
                .coversPlayer($sheetCount)
        }
        .deviceRecordingSheet($recordingDraft, sheets: $sheetCount)
        .overlay(alignment: .top) { switchNotice }
        .overlay(alignment: .top) { surfedChannel }
        .task(id: session.channel.id) { await session.findCopies() }
        // Fewer channels are left once a folder is locked.
        .onChange(of: store.channels.count) { session.readStrip() }
        .liveRecorder(recorder) { recordingDraft = IOSRecordingDraft(channel: $0, program: $1) }
        .alert(session.startQuestion?.title ?? "", isPresented: Binding(
            get: { session.startQuestion != nil },
            // Dismissed without a choice: no. After a choice this is a no-op.
            set: { if !$0 { session.startQuestion?.answer(false) } }
        ), presenting: session.startQuestion) { question in
            Button(question.yes) { question.answer(true) }
            Button(question.no, role: .cancel) { question.answer(false) }
        } message: { question in
            Text(verbatim: question.message)
        }
        .onReceive(NotificationCenter.default.publisher(for: CaptionAppearance.changedNotification)) { _ in
            captionStyle = CaptionAppearance.current()
        }
    }

    /// The bar reaching back over the rewind window, split at the earlier
    /// programmes it covers (at most four hours), on the session axis.
    private func liveScrub(now: Date) -> IOSLiveScrub? {
        let window = player.liveWindow
        guard let range = window.seekableRange, window.edgeTime > range.lowerBound else { return nil }
        let onAir = store.program(for: session.channel, at: now) ?? store.getCurrentProgram(for: session.channel)
        let earlier = onAir.map {
            store.getPrograms(for: session.channel,
                              startDate: now.addingTimeInterval(-LiveTimelineLayout.maximumLookback),
                              endDate: $0.startTime)
        } ?? []
        guard let layout = LiveTimelineLayout(
            now: now, program: onAir, earlierPrograms: earlier,
            seekWindowSeconds: window.edgeTime - range.lowerBound,
            behindLiveSeconds: max(0, window.edgeTime - window.playhead)
        ) else { return nil }
        // Wall clock to session axis: the edge is now.
        let span = layout.end.timeIntervalSince(layout.start)
        func onAxis(_ date: Date) -> Double { window.edgeTime - now.timeIntervalSince(date) }
        return IOSLiveScrub(
            bar: onAxis(layout.start)...max(onAxis(layout.end), onAxis(layout.start) + 1),
            sections: layout.boundaries.map { onAxis(layout.start.addingTimeInterval(span * $0)) }
        )
    }

    /// The programme at the playhead: behind live, that is in the past.
    private func programme(at date: Date) -> UnifiedProgram? {
        let window = player.liveWindow
        let behind = window.isAtLiveEdge ? 0 : max(0, window.edgeTime - window.playhead)
        return store.program(for: session.channel, at: date.addingTimeInterval(-behind - session.liveLag))
    }

    private var failure: IOSPlayerFailure? {
        if let notice = session.notice { return IOSPlayerFailure(message: notice, canRetry: true) }
        guard case .failed(let message) = player.state else { return nil }
        return IOSPlayerFailure(message: message, canRetry: player.canRetry)
    }

    @ViewBuilder private var switchNotice: some View {
        ZStack {
            if let text = session.switchNotice {
                Text(text)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.top, 72)
                    .padding(.horizontal, 24)
                    .transition(.opacity)
                    .onAppear { AccessibilityNotification.Announcement(text).post() }
            }
        }
        .animation(.default, value: session.switchNotice)
        .allowsHitTesting(false)
    }

    @ViewBuilder private var surfedChannel: some View {
        ZStack {
            if let channel = session.surfedChannel {
                HStack(spacing: 14) {
                    IOSLiveLogo(url: channel.logoURL).frame(width: 64, height: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(channel.numberAndName).font(.headline)
                        if let programme = store.getCurrentProgram(for: channel) {
                            Text(programme.displayTitle).font(.subheadline).foregroundStyle(.white.opacity(0.7))
                        }
                    }
                    .lineLimit(1)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .glassEffect(.regular, in: .rect(cornerRadius: 22))
                .padding(.top, 72)
                .padding(.horizontal, 24)
                .transition(.opacity)
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .animation(.default, value: session.surfedChannel)
        .sensoryFeedback(.selection, trigger: session.surfedChannel) { $1 != nil }
        .allowsHitTesting(false)
    }

    private func showInfo(_ programme: UnifiedProgram?) {
        info = LiveProgrammeSelection(channel: session.channel, program: programme)
    }

    private func menu(programme: UnifiedProgram?) -> some View {
        IOSLivePlayerMenu(
            channel: session.channel,
            isMuted: player.isMuted,
            quality: session.copies.count > 1 ? ChannelVariants.label(for: session.channel).title : nil,
            showChannels: { showsChannels = true },
            showQuality: { showsVariants = true },
            showInfo: programme.map { programme in { showInfo(programme) } },
            openMultiview: { controller.openMultiview() },
            pictureInPicture: controller.isPictureInPicturePossible ? { controller.startPictureInPicture() } : nil,
            toggleMute: { player.setMuted(!player.isMuted) }
        ) {
            glassLabel(systemImage: "ellipsis")
        }
    }

    @ViewBuilder
    private func recordButton(programme: UnifiedProgram?) -> some View {
        let channel = session.channel
        if store.canRecord(programme, on: channel) {
            if let recording = store.activeRecording(for: programme, on: channel) {
                Menu {
                    Button(recording.status == .recording ? "Stop Recording" : "Cancel Recording",
                           systemImage: "stop.circle", role: .destructive) { recorder.cancel(recording) }
                    if recording.ruleIsSeries {
                        Button("Cancel Series", systemImage: "square.stack.3d.up.slash", role: .destructive) {
                            recorder.cancelSeries(of: recording)
                        }
                    }
                } label: {
                    glassLabel(systemImage: "record.circle.fill").foregroundStyle(.red)
                }
                .accessibilityLabel("Recording")
            } else {
                glassButton("Record", systemImage: "record.circle") {
                    recorder.isInPlayer = true
                    recorder.offerRecording(programme, on: channel)
                }
                .disabled(recorder.isLoadingOptions)
            }
        } else {
            glassButton("Record", systemImage: "record.circle") {
                recordingDraft = IOSRecordingDraft(channel: channel, program: programme)
            }
        }
    }

    private func glassButton(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { glassLabel(systemImage: systemImage) }
            .accessibilityLabel(title)
    }

    private func glassLabel(systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(.body.weight(.semibold))
            .frame(width: 44, height: 44)
            .glassEffect(.regular.interactive(), in: .circle)
    }
}
