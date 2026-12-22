// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI
import WidgetKit

@main
struct RivuletWidgets: WidgetBundle {
    var body: some Widget {
        ToWatchWidget()
        ArrivalsWidget()
        TeamsWidget()
        MatchActivityWidget()
    }
}

/// What was started and the Watchlist.
struct ToWatchWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "toWatch", provider: PosterProvider { $0.toWatch }) {
            PosterWidgetView(heading: "To Watch", empty: "Nothing to continue", entry: $0)
        }
        .configurationDisplayName("To Watch")
        .description("Movies and shows you started, then your Watchlist.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

/// What the libraries got last.
struct ArrivalsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "arrivals", provider: PosterProvider { $0.arrivals }) {
            PosterWidgetView(heading: "Just Added", empty: "Nothing new", entry: $0)
        }
        .configurationDisplayName("Just Added")
        .description("The newest movies and shows on your servers.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct PosterEntry: TimelineEntry {
    let date = Date.now
    let titles: [WidgetSnapshot.Title]
}

/// One entry: the app asks for a new one when its rows change.
struct PosterProvider: TimelineProvider {
    let titles: @Sendable (WidgetSnapshot) -> [WidgetSnapshot.Title]

    private var entry: PosterEntry { PosterEntry(titles: WidgetStore().map { titles($0.read()) } ?? []) }

    func placeholder(in context: Context) -> PosterEntry { PosterEntry(titles: []) }
    func getSnapshot(in context: Context, completion: @escaping (PosterEntry) -> Void) { completion(entry) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<PosterEntry>) -> Void) {
        completion(Timeline(entries: [entry], policy: .never))
    }
}
