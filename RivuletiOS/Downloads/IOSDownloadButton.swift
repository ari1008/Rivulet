// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// Download, a progress ring, or a filled arrow with Play and Remove: a title page's button, or an icon at the end of a row.
struct IOSDownloadButton: View {
    enum Style { case icon, block }

    let item: MediaItem
    var style = Style.icon
    @EnvironmentObject private var downloads: DownloadCenter
    @EnvironmentObject private var plex: PlexSession
    @EnvironmentObject private var browse: BrowseStore
    @Environment(\.plexActions) private var actions

    var body: some View {
        if let record = downloads.record(for: item.ref) {
            Menu {
                Section(record.statusText) {
                    switch record.state {
                    case .completed:
                        Button("Play", systemImage: "play.fill") { actions.play(item) }
                    case .failed:
                        Button("Retry Download", systemImage: "arrow.clockwise") { downloads.retry(recordID: record.id) }
                    default:
                        EmptyView()
                    }
                    Button(record.state.isSettled ? "Remove Download" : "Cancel Download",
                           systemImage: "trash", role: .destructive) {
                        downloads.delete(recordID: record.id)
                    }
                }
            } label: {
                label(record.state == .completed ? "Downloaded" : "Downloading") { icon(record) }
            }
            .modifier(IOSDownloadButtonStyle(style: style))
            .accessibilityLabel("Download")
            .accessibilityValue([record.statusText, record.percentText].compactMap { $0 }.joined(separator: ", "))
        } else {
            Button { actions.download(item) } label: {
                label("Download") { Image(systemName: "arrow.down.to.line") }
            }
            .modifier(IOSDownloadButtonStyle(style: style))
            .disabled(!browse.canDownload(item))
            .accessibilityLabel("Download")
        }
    }

    @ViewBuilder
    private func label(_ title: LocalizedStringKey, icon: () -> some View) -> some View {
        switch style {
        case .icon: icon().foregroundStyle(AppTheme.text).frame(width: 44, height: 44).contentShape(.rect)
        case .block:
            HStack(spacing: 8) { icon(); Text(title) }.frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func icon(_ record: DownloadRecord) -> some View {
        switch record.state {
        case .completed:
            // Not a checkmark: the list button near it uses one.
            Image(systemName: "arrow.down.circle.fill")
        case .failed:
            Image(systemName: "exclamationmark")
        default:
            // The App Store's ring: track, filled arc, stop square.
            ZStack {
                Circle().stroke(.secondary.opacity(0.4), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: record.progress ?? 0)
                    .stroke(.primary, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                RoundedRectangle(cornerRadius: 1.5).frame(width: 7, height: 7)
            }
            .frame(width: 19, height: 19)
            .animation(.easeOut(duration: 0.3), value: record.progress)
        }
    }
}

private struct IOSDownloadButtonStyle: ViewModifier {
    let style: IOSDownloadButton.Style

    func body(content: Content) -> some View {
        switch style {
        case .icon: content.buttonStyle(.plain)
        case .block: content.buttonStyle(.appRaised)
        }
    }
}
