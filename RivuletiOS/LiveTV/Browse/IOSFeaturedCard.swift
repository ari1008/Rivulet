// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The programme on top of the viewer's Live TV page. A picture and never the channel itself: a subscription may allow
/// one stream only.
struct IOSFeaturedCard: View {
    let featured: FeaturedProgramme
    let actions: IOSLiveActions
    @ScaledMetric(relativeTo: .title2) private var height: CGFloat = 330
    /// An iPhone on its side is not much taller than the card.
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        Button { actions.play(featured.channel) } label: {
            TimelineView(.everyMinute) { context in card(at: context.date) }
        }
        .buttonStyle(.plain)
        .contextMenu { IOSLiveMenuContent(sections: actions.menu(featured.channel, featured.program)) }
    }

    private func card(at now: Date) -> some View {
        IOSLiveArtwork(channel: featured.channel, program: featured.program, maxPixelSize: 1280)
            .frame(maxWidth: .infinity)
            .frame(height: verticalSizeClass == .compact ? min(height, 230) : height)
            .overlay {
                LinearGradient(colors: [.clear, AppTheme.background.opacity(0.95)], startPoint: UnitPoint(x: 0.5, y: 0.3), endPoint: UnitPoint(x: 0.5, y: 0.85))
            }
            .overlay(alignment: .topLeading) {
                IOSLivePill(text: String(localized: "Live"), dot: false, style: .red).padding(14)
            }
            .overlay(alignment: .bottom) { caption(at: now).padding(16) }
            .clipShape(.rect(cornerRadius: 20))
            .contentShape(.rect(cornerRadius: 20))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([featured.title, detail].compactMap(\.self).joined(separator: ", "))
            .accessibilityHint("Plays the channel")
    }

    private func caption(at now: Date) -> some View {
        let progress = featured.program?.progress(at: now)
        return VStack(spacing: 10) {
            HStack(spacing: 12) {
                IOSChannelRing(station: Station(featured.channel), progress: progress, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: featured.title)
                        .font(.title2.weight(.heavy))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    if let detail { Text(verbatim: detail).font(.subheadline).lineLimit(1) }
                }
                .foregroundStyle(AppTheme.text)
                Spacer(minLength: 0)
            }
            if let progress { IOSProgressBar(fraction: progress) }
            // Drawn, not a button of its own: the whole card plays the channel.
            Label("Watch", systemImage: "play.fill")
                .font(.callout.bold())
                .foregroundStyle(AppTheme.onProminent)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(AppTheme.prominent, in: .rect(cornerRadius: 12))
        }
    }

    /// "Canal+ Foot, until 22:50". Nothing beside a channel that shows alone.
    private var detail: String? {
        guard let program = featured.program else { return featured.match == nil ? nil : featured.channel.plainName }
        return "\(featured.channel.plainName) · \(program.untilText)"
    }
}
