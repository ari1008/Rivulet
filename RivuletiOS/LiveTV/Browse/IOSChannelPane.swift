// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Beside the list on an iPad: what the chosen channel shows, what to do with it, and what follows. It never plays the
/// channel by itself.
struct IOSChannelPane: View {
    let channel: UnifiedChannel
    /// The match it was put forward for.
    var match: SportEvent?
    let actions: IOSLiveActions
    @ObservedObject private var store = LiveTVDataStore.shared

    var body: some View {
        TimelineView(.everyMinute) { context in
            let program = store.program(for: channel, at: context.date)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    picture(program, at: context.date)
                    HStack(spacing: 12) {
                        Button { actions.play(channel) } label: { Label("Watch", systemImage: "play.fill").frame(maxWidth: .infinity) }
                            .buttonStyle(.appProminent)
                        IOSRecordButton(channel: channel, program: program) { actions.recordHere(channel, program) }
                        IOSFavoriteButton(channel: channel)
                    }
                    if let description = program?.description, !description.isEmpty {
                        Text(verbatim: description).font(.callout).foregroundStyle(AppTheme.secondaryText).lineLimit(4)
                    }
                    following(after: context.date)
                }
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func picture(_ program: UnifiedProgram?, at now: Date) -> some View {
        IOSLiveArtwork(channel: channel, program: program, maxPixelSize: 1600)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay { LinearGradient(colors: [.clear, AppTheme.background.opacity(0.9)], startPoint: .center, endPoint: .bottom) }
            .overlay(alignment: .bottom) {
                HStack(spacing: 14) {
                    IOSChannelRing(station: Station(channel), progress: program?.progress(at: now), size: 58)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: match?.name ?? program?.displayTitle ?? channel.plainName).font(.title.weight(.heavy)).lineLimit(2)
                        if let program {
                            Text(verbatim: "\(channel.plainName) · \(program.timeRange)").font(.subheadline).lineLimit(1)
                        }
                    }
                    .foregroundStyle(AppTheme.text)
                    .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    IOSLivePill(text: String(localized: "Live"), dot: false, style: .red)
                }
                .padding(22)
            }
            .clipShape(.rect(cornerRadius: 20))
            .contentShape(.rect(cornerRadius: 20))
            // The picture belongs to one programme of one channel.
            .id([channel.id, program?.displayTitle])
            .onTapGesture { if let program { actions.details(LiveProgrammeSelection(channel: channel, program: program)) } }
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func following(after now: Date) -> some View {
        let next = (store.epg[channel.id] ?? []).lazy.filter { $0.startTime > now && $0.isRealProgramme }.prefix(3)
        if !next.isEmpty {
            Text("Next on \(channel.plainName)").font(.title3.bold()).foregroundStyle(AppTheme.text)
            HStack(alignment: .top, spacing: 14) {
                ForEach(Array(next)) { program in
                    Button { actions.details(LiveProgrammeSelection(channel: channel, program: program)) } label: { card(program) }
                        .buttonStyle(.plain)
                        .contextMenu { IOSLiveMenuContent(sections: actions.menu(channel, program)) }
                }
            }
        }
    }

    private func card(_ program: UnifiedProgram) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            IOSLiveArtwork(channel: channel, program: program, maxPixelSize: 480)
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 12))
                .padding(.bottom, 6)
            Text(program.startTime, format: .dateTime.hour().minute()).font(.footnote).foregroundStyle(AppTheme.secondaryText)
            Text(verbatim: program.displayTitle).font(.subheadline.bold()).foregroundStyle(AppTheme.text).lineLimit(2)
            if let category = program.category { Text(verbatim: category).font(.footnote).foregroundStyle(AppTheme.secondaryText).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
