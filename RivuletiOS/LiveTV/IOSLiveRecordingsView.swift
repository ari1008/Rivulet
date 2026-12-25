// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// Upcoming recordings and the rules behind them, across every source that records, with what Dispatcharr has finished
/// and what this device makes.
struct IOSLiveRecordingsView: View {
    @ObservedObject private var store = LiveTVDataStore.shared
    @ObservedObject private var deviceRecorder = DeviceRecorder.shared
    @StateObject private var recorder = LiveRecorder()
    @State private var rules: [LiveTVRecordingRule] = []
    @State private var isLoading = true
    @State private var deleting: LiveTVScheduledRecording?

    private var upcoming: [LiveTVScheduledRecording] {
        store.scheduledRecordings
            .filter(\.isActive)
            .sorted { $0.startTime < $1.startTime }
    }

    var body: some View {
        List {
            if let issue = store.recordingsIssue, !isLoading {
                Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            }
            if upcoming.isEmpty, !isLoading, store.recordingsIssue == nil, deviceRecorder.plans.isEmpty, deviceRecorder.visibleRecordings.isEmpty,
               store.finishedRecordings.isEmpty {
                Text("Nothing is scheduled. Long-press a programme in the guide to record it.")
                    .foregroundStyle(.secondary)
            }
            IOSDeviceRecordingSections()
            if !upcoming.isEmpty { Section("Upcoming") {
                ForEach(upcoming) { recording in
                    row(recording)
                        .swipeActions {
                            Button(recording.status == .recording ? "Stop" : "Cancel", role: .destructive) {
                                recorder.cancel(recording)
                            }
                            if recording.ruleIsSeries {
                                Button("Cancel Series") { recorder.cancelSeries(of: recording) }
                                    .tint(.orange)
                            }
                        }
                        .contextMenu {
                            Button(recording.status == .recording ? "Stop Recording" : "Cancel Recording",
                                   systemImage: "stop.circle", role: .destructive) { recorder.cancel(recording) }
                            if recording.ruleIsSeries {
                                Button("Cancel Series", systemImage: "square.stack.3d.up.slash", role: .destructive) {
                                    recorder.cancelSeries(of: recording)
                                }
                            }
                        }
                }
            } }
            IOSServerRecordingSection(deleting: $deleting)
            if !rules.isEmpty {
                Section("Series and Rules") {
                    ForEach(rules) { rule in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.title)
                            if let detail = rule.detail, !detail.isEmpty {
                                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            Button("Delete Rule", role: .destructive) {
                                recorder.delete(rule) { Task { await reload() } }
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if isLoading, upcoming.isEmpty, rules.isEmpty, store.finishedRecordings.isEmpty { ProgressView() }
        }
        .pageTitle(String(localized: "Recordings"), display: .automatic)
        .task { await reload() }
        .refreshable { await reload() }
        .onChange(of: store.scheduledRecordings) { Task { rules = await store.recordingRules() } }
        .liveRecorder(recorder)
        .alert("Delete Recording from the Mac?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } },
               presenting: deleting) { recording in
            Button("Delete", role: .destructive) { recorder.cancel(recording) }
            Button("Cancel", role: .cancel) {}
        } message: { recording in
            Text("“\(recording.title)” is erased from the Mac for good. A copy downloaded to this device stays.")
        }
    }

    private func reload() async {
        await store.refreshScheduledRecordings()
        rules = await store.recordingRules()
        isLoading = false
    }

    private func row(_ recording: LiveTVScheduledRecording) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(recording.title)
                if let subtitle = recording.subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline)
                }
                Text(detail(recording))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if recording.status == .recording {
                IOSLivePill(text: String(localized: "REC"), dot: true, style: .red)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(recording.status == .recording ? String(localized: "Recording now") : "")
    }

    private func detail(_ recording: LiveTVScheduledRecording) -> String {
        let day = Calendar.current.isDateInToday(recording.startTime)
            ? String(localized: "Today")
            : recording.startTime.formatted(.dateTime.weekday(.wide).month().day())
        let time = Date.FormatStyle.dateTime.hour().minute()
        let range = String(localized: "\(recording.startTime.formatted(time)) to \(recording.endTime.formatted(time))")
        return [day, range, recording.channelName].compactMap { $0 }.joined(separator: " · ")
    }
}
