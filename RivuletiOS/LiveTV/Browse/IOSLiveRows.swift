// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// A row's title, and what leads to all of it.
struct IOSLiveRowHeader: View {
    let title: String
    var showAll: (() -> Void)?

    var body: some View {
        HStack {
            Text(verbatim: title)
                .font(.title3.bold())
                .foregroundStyle(AppTheme.text)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let showAll {
                Button(action: showAll) {
                    HStack(spacing: 4) {
                        Text("See All")
                        Image(systemName: "chevron.forward").imageScale(.small)
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.secondaryText)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("See All, \(title)")
            }
        }
        .frame(minHeight: 44)
    }
}

/// Channels as round logos.
struct IOSChannelRingRow: View {
    let items: [LiveCardItem]
    let actions: IOSLiveActions
    @ScaledMetric private var width: CGFloat = 72

    var body: some View {
        TimelineView(.everyMinute) { context in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 8) {
                    ForEach(items) { item in
                        if let channel = item.channel { ring(channel, item.program, at: context.date) }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, IOSShelfGeometry.leading, for: .scrollContent)
        }
    }

    private func ring(_ channel: UnifiedChannel, _ program: UnifiedProgram?, at now: Date) -> some View {
        Button { actions.play(channel) } label: {
            VStack(spacing: 6) {
                IOSChannelRing(station: Station(channel), progress: program?.progress(at: now), size: 64)
                Text(verbatim: channel.plainName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.text)
                    .lineLimit(1)
            }
            .frame(width: width)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([channel.plainName, program?.displayTitle].compactMap(\.self).joined(separator: ", "))
        .accessibilityHint("Plays the channel")
        .contextMenu { IOSLiveMenuContent(sections: actions.menu(channel, program)) }
    }
}
