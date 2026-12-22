// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The player's Details sheet: the media facts, then the engine's live stats, read again each
/// second so the HDR and Dolby Vision rows settle while it is open.
struct IOSPlayerDetailsPane: View {
    /// Not observed, and never a closure: the player screen redraws with every clock tick, and a
    /// value that differs each time would rebuild this whole list along with it.
    let session: IOSPlexPlayback
    /// Fixed for the same reason: `.now` would be a new schedule at every redraw.
    private static let clockStart = Date(timeIntervalSinceReferenceDate: 0)
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: Self.clockStart, by: 1)) { _ in
                List {
                    ForEach(sections, id: \.title) { section in
                        Section(section.title) {
                            ForEach(Array(section.rows.enumerated()), id: \.offset) { _, row in
                                if let label = row.label {
                                    LabeledContent(label) { Text(verbatim: row.value).monospacedDigit() }
                                } else {
                                    Text(verbatim: row.value)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var sections: [PlaybackDetails.Section] {
        PlaybackDetails.sections(for: session.request, host: session.player.detailsHost, stats: session.player.advancedStats())
    }
}
