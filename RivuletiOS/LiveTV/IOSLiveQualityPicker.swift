// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// The copies of the channel being watched, best picture first. Picking one switches in place.
struct IOSLiveQualityPicker: View {
    let variants: [UnifiedChannel]
    let current: UnifiedChannel
    let onPick: (UnifiedChannel) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(variants) { row($0) }
                .navigationTitle("Quality")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(role: .confirm) { dismiss() }
                            .keyboardShortcut(.cancelAction)
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ channel: UnifiedChannel) -> some View {
        let label = ChannelVariants.label(for: channel)
        return Button {
            onPick(channel)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Text(label.title)
                    .font(.headline)
                    .frame(minWidth: 72, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(channel.name)
                    if let folder = label.folder { Text(folder).font(.subheadline).foregroundStyle(.secondary) }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if channel.id == current.id {
                    Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(channel.id == current.id ? .isSelected : [])
    }
}
