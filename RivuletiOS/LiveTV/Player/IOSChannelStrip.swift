// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The channels around the one on screen, along the bottom of the player. A tap changes channel without leaving the picture.
struct IOSChannelStrip: View, Equatable {
    let stations: [Station]
    let selection: String?
    let select: (UnifiedChannel) -> Void
    /// The viewer is still at it: the controls stay up.
    let keepControls: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The player redraws several times a second, and its closures are new each time.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.selection == rhs.selection && lhs.stations.count == rhs.stations.count
            && lhs.stations.first?.id == rhs.stations.first?.id && lhs.stations.last?.id == rhs.stations.last?.id
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    ForEach(stations) { station in
                        IOSChannelStripCard(station: station, isSelected: station.id == selection) {
                            keepControls()
                            if station.id != selection { select(station.channel) }
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .fixedSize(horizontal: false, vertical: true)
            .onAppear { center(in: proxy) }
            .onChange(of: selection) { withAnimation(reduceMotion ? nil : .default) { center(in: proxy) } }
            .onScrollGeometryChange(for: Int.self) { Int($0.contentOffset.x / 40) } action: { _, _ in keepControls() }
        }
    }

    private func center(in proxy: ScrollViewProxy) {
        // An optional is no station's id.
        if let selection { proxy.scrollTo(selection, anchor: .center) }
    }
}

private struct IOSChannelStripCard: View {
    let station: Station
    let isSelected: Bool
    let action: () -> Void
    @ObservedObject private var store = LiveTVDataStore.shared
    @ScaledMetric private var width: CGFloat = 196

    var body: some View {
        TimelineView(.everyMinute) { context in
            let program = station.copies.lazy.compactMap { store.program(for: $0, at: context.date) }.first
            Button(action: action) { card(program, progress: program?.progress(at: context.date)) }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }

    private func card(_ program: UnifiedProgram?, progress: Double?) -> some View {
        HStack(spacing: 10) {
            IOSChannelRing(station: station, progress: progress, size: 42)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: station.listName).font(.caption.weight(.medium)).opacity(0.7)
                Text(verbatim: program?.displayTitle ?? String(localized: "No Guide")).font(.footnote.bold())
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(isSelected ? AppTheme.onProminent : AppTheme.text)
        .padding(8)
        .frame(width: width)
        .background(isSelected ? AppTheme.prominent : AppTheme.raisedSurface.opacity(0.85), in: .rect(cornerRadius: 14))
        .contentShape(.rect(cornerRadius: 14))
    }
}
