// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// What Dispatcharr has finished recording: played from there, or copied to this device.
struct IOSServerRecordingSection: View {
    @ObservedObject private var store = LiveTVDataStore.shared
    /// The one the viewer asked to erase from the server.
    @Binding var deleting: LiveTVScheduledRecording?

    var body: some View {
        let recordings = store.finishedRecordings
        if !recordings.isEmpty {
            Section("Recorded on Dispatcharr") {
                ForEach(recordings) { IOSServerRecordingRow(recording: $0, deleting: $deleting) }
            }
            .task(id: recordings.contains { $0.finished?.state == .preparing }) {
                // The file comes a little after the end.
                while !Task.isCancelled, store.finishedRecordings.contains(where: { $0.finished?.state == .preparing }) {
                    try? await Task.sleep(for: .seconds(10))
                    if !Task.isCancelled { await store.refreshScheduledRecordings() }
                }
            }
        }
    }
}

private struct IOSServerRecordingRow: View {
    let recording: LiveTVScheduledRecording
    @Binding var deleting: LiveTVScheduledRecording?
    @ObservedObject private var recorder = DeviceRecorder.shared
    @EnvironmentObject private var playback: IOSPlaybackController
    @State private var length: TimeInterval?

    private var state: LiveTVScheduledRecording.Finished.State? { recording.finished?.state }
    private var copy: DeviceRecording? { recorder.copy(of: recording) }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(recording.title)
                if let subtitle = recording.subtitle, !subtitle.isEmpty { Text(subtitle).font(.subheadline) }
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                if let note { Text(note).font(.subheadline).foregroundStyle(.secondary) }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if state == .preparing { ProgressView() }
            if state == .ready {
                if copy == nil || copy?.status == .failed {
                    IOSRecordingButton("Download to This Device", systemImage: "arrow.down.circle") { recorder.download(recording) }
                } else if let copy, copy.status == .archiving {
                    IOSRecordingButton("Cancel Download", systemImage: "stop.circle") { recorder.delete(copy) }
                }
                IOSRecordingButton("Play", systemImage: "play.circle", action: play)
            }
        }
        .swipeActions {
            if state != .preparing {
                // Not destructive by role: the row stays until the viewer has confirmed.
                Button("Delete from the Mac", systemImage: "trash") { deleting = recording }.tint(.red)
            }
        }
        .contextMenu {
            if state == .ready {
                Button("Play", systemImage: "play", action: play)
                if copy == nil || copy?.status == .failed {
                    Button("Download to This Device", systemImage: "arrow.down.circle") { recorder.download(recording) }
                }
            }
            if state != .preparing {
                Button("Delete from the Mac", systemImage: "trash", role: .destructive) { deleting = recording }
            }
        }
        .task(id: state) {
            if state == .ready { length = await LiveTVDataStore.shared.recordedLength(of: recording) }
        }
    }

    private func play() {
        let subtitle = recording.channelName ?? ""
        if let copy, copy.isPlayable, copy.status == .completed {
            playback.start(IOSVideoPlayback(title: recording.title, subtitle: subtitle, file: recorder.file(of: copy)))
        } else {
            Task {
                guard let request = await LiveTVDataStore.shared.recordedFile(recording.id, on: recording.sourceId) else { return }
                playback.start(IOSVideoPlayback(title: recording.title, subtitle: subtitle, request: request))
            }
        }
    }

    private var detail: String {
        [recording.startTime.formatted(date: .abbreviated, time: .shortened), recording.channelName, lengthText,
         state == .ready && recording.finished?.isCutShort == true ? String(localized: "Cut short") : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// The length alone, or beside the one planned when more than a minute is missing.
    private var lengthText: String? {
        guard let length, let planned = recording.finished?.plannedLength else { return nil }
        guard planned - length > 60 else { return format(length) }
        return String(localized: "\(format(length)) of \(format(planned))")
    }

    private func format(_ length: TimeInterval) -> String {
        let units: Set<Duration.UnitsFormatStyle.Unit> = length < 60 ? [.seconds] : [.hours, .minutes]
        return Duration.seconds(length).formatted(.units(allowed: units, width: .abbreviated))
    }

    private var note: String? {
        switch state {
        case .preparing: return String(localized: "Dispatcharr is preparing the file")
        case .failed: return String(localized: "The recording failed")
        case .ready, nil: break
        }
        return switch copy?.status {
        case .archiving: copy?.downloadNote
        case .completed: String(localized: "Downloaded")
        case .failed: copy?.problem ?? String(localized: "Failed")
        default: nil
        }
    }
}
