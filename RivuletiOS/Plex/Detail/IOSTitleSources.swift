// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import SwiftUI

/// The files a title's page can play: its own, and those of its copies on other servers and libraries.
@MainActor
final class IOSTitleSources: ObservableObject {
    /// What Play starts: the movie or episode itself, or a show's next episode.
    @Published private(set) var subject: MediaItemDetail?
    @Published private var copies: [VersionPicker.Copy] = []

    var options: [VersionPicker.Option] {
        subject.map { VersionPicker.options(for: $0, copies: copies) } ?? []
    }

    var summary: SourceSummary? {
        subject.flatMap { subject in
            SourceSummary(server: MediaProviderRegistry.shared.provider(for: subject.item.ref.providerID)?.displayName, options: options, copies: copies)
        }
    }

    /// "4K" or "HD", for the line under the title.
    var definition: String? { subject.flatMap { VersionRanking.ordered($0.mediaSources).first?.definitionBadge } }

    /// The title's own files first, then the other libraries' and servers' copies.
    func load(_ detail: MediaItemDetail?, playTarget: MediaItem?, libraries: [MediaLibrary]) async {
        subject = nil
        copies = []
        guard let detail, let subject = await TitleCopies.subject(of: detail, playTarget: playTarget), !Task.isCancelled else { return }
        self.subject = subject
        let servers = TitleCopies.servers(for: detail.item, libraries: libraries)
        guard !servers.isEmpty else { return }
        let found = await TitleCopies.versions(of: subject, on: servers)
        guard !Task.isCancelled else { return }
        copies = found.copies
    }
}

/// "Play from Plex, 4K", which opens every file to pick another one.
struct IOSDetailSourceRow: View {
    @ObservedObject var sources: IOSTitleSources
    @Environment(\.plexActions) private var actions

    var body: some View {
        if let subject = sources.subject?.item, let summary = sources.summary {
            let options = sources.options
            Menu {
                ForEach(Array(zip(options.indices, VersionPicker.labels(for: options))), id: \.0) { index, label in
                    Button(label) { play(options[index], of: subject) }
                }
            } label: {
                label(summary)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
        }
    }

    private func label(_ summary: SourceSummary) -> some View {
        HStack(spacing: 8) {
            Text("Play from \(Text(verbatim: summary.current).foregroundStyle(AppTheme.text).fontWeight(.semibold))")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: summary.alternatives).fontWeight(.semibold)
            Image(systemName: "chevron.down").imageScale(.small).accessibilityHidden(true)
        }
        .font(.subheadline)
        .foregroundStyle(AppTheme.secondaryText)
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 48)
        .background(AppTheme.surface, in: .rect(cornerRadius: 12))
        .contentShape(.rect(cornerRadius: 12))
    }

    private func play(_ option: VersionPicker.Option, of subject: MediaItem) {
        switch VersionPicker.pick(option, playTarget: nil, shown: subject) {
        case .version(let id): actions.playVersion(subject, id)
        case .item(let copy, let id):
            // The copy carries this page's resume point when that is further in.
            let offset = copy.userState.viewOffset
            actions.playCopy(copy, id, offset > 0 ? offset : nil)
        }
    }
}
