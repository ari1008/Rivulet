// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// A station and what it shows now: a picture, the logo in its ring, and three lines of text.
struct IOSChannelRow: View {
    enum Style {
        /// On an iPhone, the ring sits over the picture.
        case compact
        /// In a column beside the programme, the ring closes the line.
        case column(isSelected: Bool)
    }

    let station: Station
    let style: Style
    let actions: IOSLiveActions
    let select: (UnifiedProgram?) -> Void
    @ObservedObject private var store = LiveTVDataStore.shared

    var body: some View {
        TimelineView(.everyMinute) { context in
            // Copies of one station do not all have a guide.
            row(station.copies.lazy.compactMap { store.program(for: $0, at: context.date) }.first, at: context.date)
        }
        .onAppear { store.channelAppeared(station.channel) }
    }

    private func row(_ program: UnifiedProgram?, at now: Date) -> some View {
        Button { select(program) } label: { line(program, at: now) }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .contextMenu { IOSLiveMenuContent(sections: actions.menu(station.channel, program)) }
    }

    private var isSelected: Bool {
        if case .column(let isSelected) = style { isSelected } else { false }
    }

    @ViewBuilder
    private func line(_ program: UnifiedProgram?, at now: Date) -> some View {
        let progress = program?.progress(at: now)
        switch style {
        case .compact:
            HStack(spacing: 14) {
                artwork(program, width: 156, radius: 12)
                    .overlay(alignment: .bottomLeading) {
                        IOSChannelRing(station: station, progress: progress, size: 46).offset(x: -6, y: 4)
                    }
                text(program)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .contentShape(.rect)
        case .column:
            HStack(spacing: 14) {
                artwork(program, width: 112, radius: 9)
                text(program)
                Spacer(minLength: 0)
                IOSChannelRing(station: station, progress: progress, size: 44)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(isSelected ? AppTheme.raisedSurface : .clear, in: .rect(cornerRadius: 16))
            .contentShape(.rect)
        }
    }

    private func artwork(_ program: UnifiedProgram?, width: CGFloat, radius: CGFloat) -> some View {
        IOSLiveArtwork(channel: station.channel, program: program, maxPixelSize: 480, showsLogo: false)
            .frame(width: width, height: width * 9 / 16)
            .clipShape(.rect(cornerRadius: radius))
            // Another programme brings its own picture.
            .id(program?.startTime)
    }

    private func text(_ program: UnifiedProgram?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: station.listName)
                .font(.footnote.weight(.medium))
                .foregroundStyle(AppTheme.secondaryText)
                .lineLimit(1)
            Text(verbatim: program?.displayTitle ?? String(localized: "No Guide"))
                .font(.callout.bold())
                .foregroundStyle(program == nil ? AppTheme.secondaryText : AppTheme.text)
                .lineLimit(2)
            if let program {
                Text(verbatim: program.untilText).font(.footnote).foregroundStyle(AppTheme.secondaryText)
            }
        }
    }
}
