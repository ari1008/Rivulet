// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// What a channel does when touched, on every page of Live TV.
struct IOSLiveActions {
    let play: (UnifiedChannel) -> Void
    let details: (LiveProgrammeSelection) -> Void
    let recordHere: (UnifiedChannel, UnifiedProgram?) -> Void
    let menu: (UnifiedChannel, UnifiedProgram?) -> [[LiveMenuAction]]
}

/// Gives a page those actions, and holds the sheets they open.
struct IOSLiveActionHost<Content: View>: View {
    /// The channels a swipe in the player goes through.
    let channels: [UnifiedChannel]
    @ViewBuilder let content: (IOSLiveActions) -> Content
    @EnvironmentObject private var playback: IOSPlaybackController
    @StateObject private var recorder = LiveRecorder()
    @State private var selection: LiveProgrammeSelection?
    @State private var pendingPlay: UnifiedChannel?
    @State private var channelToList: UnifiedChannel?
    @State private var channelToRename: UnifiedChannel?
    @State private var recordingDraft: IOSRecordingDraft?

    var body: some View {
        content(IOSLiveActions(play: play, details: { selection = $0 }, recordHere: recordHere, menu: menu))
            .sheet(item: $selection, onDismiss: playPending) { selection in
                IOSLiveProgrammeSheet(selection: selection) { pendingPlay = $0 }
            }
            .sheet(item: $channelToList) { IOSAddToListSheet(channel: $0) }
            .channelNaming($channelToRename)
            .deviceRecordingSheet($recordingDraft)
            .liveRecorder(recorder, recordHere: recordHere)
            .environmentObject(recorder)
    }

    private func play(_ channel: UnifiedChannel) { playback.playLive(channel, page: channels) }

    private func recordHere(_ channel: UnifiedChannel, _ program: UnifiedProgram?) {
        recordingDraft = IOSRecordingDraft(channel: channel, program: program)
    }

    private func menu(_ channel: UnifiedChannel, _ program: UnifiedProgram?) -> [[LiveMenuAction]] {
        LiveMenu.sections(
            channel: channel, program: program, recorder: recorder,
            watch: play, details: { selection = $0 }, addToList: { channelToList = $0 },
            rename: { channelToRename = $0 }, recordHere: recordHere, addToMultiview: playback.openMultiview)
    }

    private func playPending() {
        guard let channel = pendingPlay else { return }
        pendingPlay = nil
        play(channel)
    }
}
