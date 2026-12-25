// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Records a programme, or stops what records it. Takes its recorder from the page (`liveRecorder`).
struct IOSRecordButton: View {
    let channel: UnifiedChannel
    let program: UnifiedProgram?
    /// For a channel no server records: this device does it.
    let recordHere: () -> Void
    @ObservedObject private var store = LiveTVDataStore.shared
    @EnvironmentObject private var recorder: LiveRecorder

    var body: some View {
        if let program, program.endTime > Date(), store.canRecord(channel) {
            if let recording = store.activeRecording(for: program) {
                stopMenu(recording)
            } else {
                button { recorder.offerRecording(program, on: channel) }.disabled(recorder.isLoadingOptions)
            }
        } else if program.map({ $0.endTime > Date() }) ?? true {
            button(action: recordHere)
        }
    }

    private func button(action: @escaping () -> Void) -> some View {
        Button(action: action) { Label("Record", systemImage: "record.circle") }.buttonStyle(.appRaised)
    }

    private func stopMenu(_ recording: LiveTVScheduledRecording) -> some View {
        Menu {
            Button(recording.status == .recording ? "Stop Recording" : "Cancel Recording",
                   systemImage: "stop.circle", role: .destructive) { recorder.cancel(recording) }
            if recording.ruleIsSeries {
                Button("Cancel Series", systemImage: "square.stack.3d.up.slash", role: .destructive) { recorder.cancelSeries(of: recording) }
            }
        } label: {
            Label(recording.status == .recording ? "Recording" : "Scheduled", systemImage: "record.circle.fill")
        }
        .menuStyle(.button)
        .buttonStyle(.appRaised)
    }
}

struct IOSFavoriteButton: View {
    let channel: UnifiedChannel
    @ObservedObject private var store = LiveTVDataStore.shared

    var body: some View {
        let isFavorite = store.isFavorite(channel)
        Button { store.toggleFavorite(channel) } label: {
            Label("Favorite", systemImage: isFavorite ? "star.fill" : "star")
        }
        .buttonStyle(.appRaised)
        .sensoryFeedback(.selection, trigger: isFavorite)
        .accessibilityLabel(isFavorite ? "Remove from Favorites" : "Add to Favorites")
    }
}
