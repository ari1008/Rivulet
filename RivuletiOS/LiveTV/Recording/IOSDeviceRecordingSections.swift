// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// Recordings made on this device: planned, running and finished.
struct IOSDeviceRecordingSections: View {
    @ObservedObject private var recorder = DeviceRecorder.shared
    @EnvironmentObject private var playback: IOSPlaybackController

    var body: some View {
        if !waiting.isEmpty {
            Section("Scheduled on This Device") { ForEach(waiting) { planRow($0) } }
        }
        if !recorder.visibleRecordings.isEmpty {
            Section("Recorded on This Device") { ForEach(recorder.visibleRecordings) { recordingRow($0) } }
        }
    }

    /// Plans not being recorded right now: those show as their recording.
    private var waiting: [DeviceRecordingPlan] {
        let running = Set(recorder.recordings.filter { $0.status == .recording }.map(\.planId))
        return recorder.plans.filter { !running.contains($0.id) }
    }

    private func planRow(_ plan: DeviceRecordingPlan) -> some View {
        row(plan.title, detail: [planTime(plan), plan.channelName, plan.archiveChannelId != nil ? String(localized: "Downloaded once it's over") : nil])
            .swipeActions { Button("Cancel", role: .destructive) { recorder.cancel(plan) } }
            .contextMenu {
                Button("Cancel Recording", systemImage: "stop.circle", role: .destructive) { recorder.cancel(plan) }
            }
    }

    private func planTime(_ plan: DeviceRecordingPlan) -> String {
        guard let window = plan.window(openOrNextAt: Date()) else { return "" }
        let time = (window.start..<window.end).formatted(date: .abbreviated, time: .shortened)
        return plan.weekdays.isEmpty ? time : String(localized: "\(time), repeats")
    }

    private func recordingRow(_ recording: DeviceRecording) -> some View {
        let file = recorder.file(of: recording)
        let isPlayable = recording.isPlayable
        return HStack {
            row(recording.title, detail: [
                recording.startedAt.formatted(date: .abbreviated, time: .shortened), recording.channelName,
                recording.bytes.formatted(.byteCount(style: .file)), note(recording),
            ])
            Spacer(minLength: 0)
            if recording.status == .recording {
                IOSLivePill(text: String(localized: "REC"), dot: true, style: .red)
                iconButton("Stop Recording", systemImage: "stop.circle") { recorder.stop(recording) }
            } else if recording.status == .failed, recording.archive != nil {
                iconButton("Try Again", systemImage: "arrow.clockwise.circle") { recorder.retry(recording) }
            } else if isPlayable {
                iconButton("Play", systemImage: "play.circle") {
                    playback.start(IOSVideoPlayback(title: recording.title, subtitle: recording.channelName, file: file))
                }
            }
        }
        .swipeActions { recordingActions(recording) }
        .contextMenu {
            if isPlayable { ShareLink(item: file) }
            recordingActions(recording)
        }
    }

    private func iconButton(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: systemImage).font(.title) }
            .buttonStyle(.borderless)
            .accessibilityLabel(title)
    }

    @ViewBuilder
    private func recordingActions(_ recording: DeviceRecording) -> some View {
        if recording.status == .recording {
            Button("Stop", systemImage: "stop.circle", role: .destructive) { recorder.stop(recording) }
        } else {
            Button("Delete", systemImage: "trash", role: .destructive) { recorder.delete(recording) }
        }
    }

    private func note(_ recording: DeviceRecording) -> String? {
        switch recording.status {
        case .recording, .completed, .stopped: nil
        case .archiving: recording.bytes > 0 ? String(localized: "Downloading") : String(localized: "Waiting to download")
        case .interrupted: String(localized: "Cut short when Rivulet closed")
        case .failed: recording.problem ?? String(localized: "Failed")
        }
    }

    private func row(_ title: String, detail: [String?]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
