// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// What to record on this device: a programme, or a channel from now on.
struct IOSRecordingDraft: Identifiable {
    let channel: UnifiedChannel
    var program: UnifiedProgram?
    var id: String { program?.id ?? channel.id }

    var plan: DeviceRecordingPlan {
        let start = program?.startTime ?? Date()
        let minutes = program.map { Int(($0.endTime.timeIntervalSince($0.startTime) / 60).rounded(.up)) } ?? 60
        return DeviceRecordingPlan(channelId: channel.id, channelName: channel.name, title: program?.displayTitle ?? channel.name,
                                   start: start, minutes: max(minutes, 1))
    }
}

extension View {
    /// The Schedule Recording sheet for `draft`.
    func deviceRecordingSheet(_ draft: Binding<IOSRecordingDraft?>, sheets: Binding<Int> = .constant(0)) -> some View {
        sheet(item: draft) { IOSScheduleRecordingSheet(channel: $0.channel, plan: $0.plan).coversPlayer(sheets) }
    }
}

/// Name, time, repeat days and margins of a recording made on this device.
struct IOSScheduleRecordingSheet: View {
    let channel: UnifiedChannel
    @State var plan: DeviceRecordingPlan
    @State private var isCheckingArchive = true
    @Environment(\.dismiss) private var dismiss

    private static let durationStep = 5

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $plan.title)
                    LabeledContent("Channel", value: plan.channelName)
                } footer: { howItRecords }
                Section {
                    DatePicker("Date and Time", selection: $plan.start)
                    Stepper(value: $plan.minutes, in: Self.durationStep...720, step: Self.durationStep) {
                        LabeledContent("Duration", value: Self.length(plan.minutes))
                    }
                    margin("Start Early", $plan.startEarlyMinutes)
                    margin("End Late", $plan.endLateMinutes)
                }
                Section("Repeat") { weekdays }
            }
            .navigationTitle("Schedule Recording")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Schedule", action: schedule)
                        .disabled(isCheckingArchive || plan.window(openOrNextAt: Date()) == nil)
                }
            }
        }
        .presentationSizing(.form)
        .task {
            plan.archiveChannelId = await ArchiveCheck.source(for: channel, in: LiveTVDataStore.shared.channels)?.id
            isCheckingArchive = false
        }
    }

    @ViewBuilder private var howItRecords: some View {
        if isCheckingArchive {
            Label { Text("Checking the channel's archive…") } icon: { ProgressView() }
        } else if plan.archiveChannelId != nil {
            Text("Downloaded from the channel's archive once it's over, even if Rivulet is closed. Don't swipe the app away in the app switcher: iPadOS then stops its downloads. Wi-Fi is used unless Download over Cellular is on.")
        } else {
            Text("Keep Rivulet open while it records. iPadOS can suspend an app in the background, which cuts the recording. Watching another channel at the same time can use a second connection of your subscription.")
        }
    }

    private func margin(_ title: LocalizedStringKey, _ minutes: Binding<Int>) -> some View {
        Picker(title, selection: minutes) {
            ForEach([0, 1, 2, 5, 10, 15, 30, 60], id: \.self) { value in
                Text(value == 0 ? String(localized: "None") : Self.length(value)).tag(value)
            }
        }
    }

    private var weekdays: some View {
        let calendar = Calendar.current
        let ordered = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        return HStack(spacing: 6) {
            ForEach(ordered, id: \.self) { day in
                let isOn = plan.weekdays.contains(day)
                Button { plan.weekdays.formSymmetricDifference([day]) } label: {
                    Text(calendar.veryShortStandaloneWeekdaySymbols[day - 1])
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(calendar.standaloneWeekdaySymbols[day - 1])
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    private static func length(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    private func schedule() {
        DeviceRecorder.shared.schedule(plan)
        if plan.archiveChannelId == nil { IOSRecordingReminders.allow() }
        dismiss()
    }
}
