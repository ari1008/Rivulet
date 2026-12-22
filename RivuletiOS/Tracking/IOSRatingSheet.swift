// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Five stars and a like, sent to every connected service on Done.
struct IOSRatingSheet: View {
    let title: TrackedTitle
    private let hub = TrackingHub.shared
    @Environment(\.dismiss) private var dismiss
    @State private var opinion: TrackingHub.Opinion

    init(title: TrackedTitle) {
        self.title = title
        _opinion = State(initialValue: TrackingHub.shared.opinion(of: title))
    }

    /// Stored as half stars, so a score given elsewhere rounds up to the star it is in.
    private var stars: Int { ((opinion.score ?? 0) + 1) / 2 }

    var body: some View {
        NavigationStack {
            VStack(spacing: 28) {
                Text(verbatim: title.title).font(.title2.bold()).multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    ForEach(1...5, id: \.self) { star in
                        Button {
                            // The star already set clears it.
                            opinion.score = stars == star ? nil : star * 2
                        } label: {
                            Image(systemName: star <= stars ? "star.fill" : "star")
                                .font(.largeTitle)
                                .foregroundStyle(.yellow)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .sensoryFeedback(.selection, trigger: opinion)
                .accessibilityElement()
                .accessibilityLabel("Stars")
                .accessibilityValue(Text(verbatim: "\(stars)/5"))
                .accessibilityAdjustableAction { direction in
                    let next = min(max(stars + (direction == .increment ? 1 : -1), 0), 5)
                    opinion.score = next == 0 ? nil : next * 2
                }
                Toggle(isOn: $opinion.liked) {
                    Label("Like", systemImage: opinion.liked ? "heart.fill" : "heart")
                }
                .toggleStyle(.button)
                .tint(.pink)
                .controlSize(.large)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Did You Like It?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Not Now", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        hub.setOpinion(opinion, of: title)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Asks about what was just finished once the player is gone, never over it or its picture in picture.
struct IOSRatingPrompt: ViewModifier {
    @ObservedObject var playback: IOSPlaybackController
    @Bindable private var hub = TrackingHub.shared
    @State private var asking: TrackedTitle?

    init(playback: IOSPlaybackController) { self.playback = playback }

    private var due: TrackedTitle? { playback.session == nil && !playback.isPresented ? hub.toRate : nil }

    func body(content: Content) -> some View {
        content
            .task(id: due) {
                guard let due else { return }
                // The player's cover has to finish closing first, or the sheet is dropped.
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled else { return }
                asking = due
                hub.toRate = nil
            }
            .sheet(item: $asking) { IOSRatingSheet(title: $0) }
    }
}
