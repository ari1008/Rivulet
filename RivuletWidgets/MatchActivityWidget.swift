// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import ActivityKit
import SwiftUI
import WidgetKit

/// A match's score on the Lock Screen and in the Dynamic Island.
struct MatchActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MatchActivityAttributes.self) { context in
            MatchBanner(match: context.attributes, score: context.state, isStale: context.isStale)
                .padding(16)
                .activityBackgroundTint(.black.opacity(0.75))
                .foregroundStyle(.white)
                .widgetURL(SportLink.url)
        } dynamicIsland: { context in
            let match = context.attributes, score = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { MatchSide(side: match.home) }
                DynamicIslandExpandedRegion(.trailing) { MatchSide(side: match.away) }
                DynamicIslandExpandedRegion(.center) { MatchMiddle(match: match, score: score, isStale: context.isStale) }
            } compactLeading: {
                HStack(spacing: 4) { TeamCrest(teamId: match.home.teamId, size: 20); Text(score.home ?? "").monospacedDigit() }
            } compactTrailing: {
                HStack(spacing: 4) { Text(score.away ?? "").monospacedDigit(); TeamCrest(teamId: match.away.teamId, size: 20) }
            } minimal: {
                Text(verbatim: score.home.flatMap { home in score.away.map { "\(home)-\($0)" } } ?? "–").font(.caption2).minimumScaleFactor(0.6)
            }
            .widgetURL(SportLink.url)
        }
    }
}

/// Both crests with the score between them.
struct MatchBanner: View {
    let match: MatchActivityAttributes
    let score: MatchScore
    let isStale: Bool

    var body: some View {
        HStack {
            MatchSide(side: match.home).frame(maxWidth: .infinity)
            MatchMiddle(match: match, score: score, isStale: isStale)
            MatchSide(side: match.away).frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct MatchSide: View {
    let side: MatchActivityAttributes.Side

    var body: some View {
        VStack(spacing: 4) {
            TeamCrest(teamId: side.teamId, size: 40)
            Text(verbatim: side.name).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

private struct MatchMiddle: View {
    let match: MatchActivityAttributes
    let score: MatchScore
    let isStale: Bool

    var body: some View {
        VStack(spacing: 2) {
            Text(verbatim: match.competitionName).font(.caption2).opacity(0.7).lineLimit(1)
            if let line = score.line {
                Text(verbatim: line).font(.title.bold()).monospacedDigit().contentTransition(.numericText())
            } else {
                Text(match.start, style: .time).font(.title2.bold()).monospacedDigit()
            }
            status.font(.caption.weight(.semibold)).lineLimit(1)
        }
    }

    @ViewBuilder private var status: some View {
        if isStale {
            Text("Open Rivulet to update").foregroundStyle(.yellow)
        } else {
            switch score.phase {
            case .live: Text(verbatim: score.clock ?? String(localized: "LIVE")).foregroundStyle(.red)
            case .finished: Text("Finished")
            case .scheduled: Text("Soon").opacity(0.7)
            }
        }
    }
}

/// A crest the app or the widget saved, or a shield.
struct TeamCrest: View {
    let teamId: String
    let size: CGFloat

    var body: some View {
        Group {
            if let store = TeamWidgetStore(), let image = UIImage(contentsOfFile: store.crestURL(teamId).path) {
                Image(uiImage: image).resizable().widgetAccentedRenderingMode(.fullColor).scaledToFit()
            } else {
                Image(systemName: "shield.fill").resizable().scaledToFit().opacity(0.4)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Opens the Sport tab.
enum SportLink {
    static let url = URL(string: "rivulet://sport")
}
