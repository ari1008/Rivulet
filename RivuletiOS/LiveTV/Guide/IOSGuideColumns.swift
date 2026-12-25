// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The guide with one channel per column, each scrolling on its own.
struct IOSGuideColumns: View {
    let sections: [ChannelSection]
    let period: GuidePeriod
    let actions: IOSLiveActions
    @Environment(\.horizontalSizeClass) private var sizeClass
    @ScaledMetric private var scale: CGFloat = 1

    private var width: CGFloat { (sizeClass == .regular ? 220 : 167) * min(scale, 1.6) }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(sections) { section in
                    ForEach(section.stations) { station in
                        // One section needs no name: the page's title gives it.
                        IOSGuideColumn(station: station, section: sections.count > 1 ? section.title : nil, period: period, actions: actions)
                            .frame(width: width)
                            .overlay(alignment: .trailing) { AppTheme.raisedSurface.frame(width: 1) }
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
    }
}

/// A channel, and what it shows from the period picked on.
private struct IOSGuideColumn: View {
    let station: Station
    let section: String?
    let period: GuidePeriod
    let actions: IOSLiveActions
    @ObservedObject private var store = LiveTVDataStore.shared

    var body: some View {
        // Copies of one station do not all have a guide.
        let source = station.copies.first { store.epg[$0.id]?.isEmpty == false }
        TimelineView(.everyMinute) { context in
            VStack(spacing: 0) {
                header
                programmes(source.flatMap { store.epg[$0.id] } ?? [], at: context.date)
                    // Another period, or a guide that has just arrived, opens on its own programme.
                    .id(Opening(period: period, hasGuide: source != nil))
            }
        }
        .onAppear { store.channelAppeared(station.channel) }
    }

    private struct Opening: Hashable {
        let period: GuidePeriod
        let hasGuide: Bool
    }

    private var header: some View {
        Button { actions.play(station.channel) } label: {
            HStack(spacing: 10) {
                IOSChannelRing(station: station, progress: nil, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: station.listName).font(.footnote.weight(.semibold)).foregroundStyle(AppTheme.text)
                    if let section { Text(verbatim: section).font(.caption2).foregroundStyle(AppTheme.secondaryText) }
                }
                .lineLimit(section == nil ? 2 : 1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 60)
            .background(AppTheme.surface)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityHint("Plays the channel")
        .contextMenu { IOSLiveMenuContent(sections: actions.menu(station.channel, nil)) }
    }

    @ViewBuilder
    private func programmes(_ guide: [UnifiedProgram], at now: Date) -> some View {
        let listing = period.listing(of: guide, now: now)
        if listing.programmes.isEmpty {
            Text("No Guide")
                .font(.footnote)
                .foregroundStyle(AppTheme.secondaryText)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, 24)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(listing.programmes) { program in
                            IOSGuideProgrammeCard(channel: station.channel, program: program, now: now, actions: actions)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .onAppear {
                    if let opening = listing.opening, opening.id != listing.programmes.first?.id { proxy.scrollTo(opening.id, anchor: .top) }
                }
            }
        }
    }
}
