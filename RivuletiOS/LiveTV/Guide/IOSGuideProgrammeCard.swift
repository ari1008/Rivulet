// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// A programme in a column of the guide: its picture, its hours, its title and its kind.
struct IOSGuideProgrammeCard: View {
    let channel: UnifiedChannel
    let program: UnifiedProgram
    let now: Date
    let actions: IOSLiveActions
    @ObservedObject private var store = LiveTVDataStore.shared
    @ObservedObject private var deviceRecorder = DeviceRecorder.shared

    var body: some View {
        let progress = program.progress(at: now)
        Button {
            if progress != nil { actions.play(channel) } else { actions.details(LiveProgrammeSelection(channel: channel, program: program)) }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                artwork(progress)
                text
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { AppTheme.raisedSurface.frame(height: 1) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(progress == nil ? "Shows the programme's details" : "Plays the channel")
        .contextMenu { IOSLiveMenuContent(sections: actions.menu(channel, program)) }
    }

    private func artwork(_ progress: Double?) -> some View {
        IOSLiveArtwork(channel: channel, program: program, maxPixelSize: 480)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay(alignment: .topTrailing) {
                if progress != nil { IOSLivePill(text: String(localized: "Live"), dot: false, style: .red).padding(6) }
            }
            .overlay(alignment: .bottom) {
                if let progress { IOSProgressBar(fraction: progress).padding(8) }
            }
            .clipShape(.rect(cornerRadius: 9))
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                // Not an interval, which adds both dates past midnight.
                Text(verbatim: "\(program.startTime.formatted(date: .omitted, time: .shortened)) – \(program.endTime.formatted(date: .omitted, time: .shortened))")
                    .lineLimit(1)
                if isRecorded {
                    Image(systemName: "record.circle.fill").foregroundStyle(AppTheme.progress).accessibilityLabel("Recording")
                }
            }
            .font(.caption)
            .foregroundStyle(AppTheme.secondaryText)
            Text(verbatim: program.displayTitle)
                .font(.subheadline.bold())
                .foregroundStyle(AppTheme.text)
                .multilineTextAlignment(.leading)
                .lineLimit(2)
            if let category = program.category {
                Text(verbatim: category).font(.caption).foregroundStyle(AppTheme.secondaryText).lineLimit(1)
            }
        }
    }

    private var isRecorded: Bool {
        store.activeRecording(for: program) != nil || deviceRecorder.plans.contains { $0.channelId == program.channelId && $0.covers(program) }
    }
}
