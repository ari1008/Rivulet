// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import SwiftUI

/// Stored once so `.onReceive` keeps one subscription; a fresh publisher per render resubscribes and loops.
@MainActor
private enum IOSLiveWhatsOnFeed {
    static let changes: AnyPublisher<Void, Never> = {
        let store = LiveTVDataStore.shared
        return Publishers.Merge4(
            store.$channels.map { _ in () },
            store.$epg.map { _ in () },
            store.$scheduledRecordings.map { _ in () },
            store.$favoriteIds.map { _ in () }
        )
        .merge(with: NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).map { _ in () })
        .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
        .eraseToAnyPublisher()
    }()
    static let tick = Timer.publish(every: 30, on: .main, in: .common).autoconnect()
}

/// What's On: the tvOS rows as Home-style rails of 16:9 cards.
struct IOSLiveWhatsOnView: View {
    let actions: IOSLiveActions
    @ObservedObject private var store = LiveTVDataStore.shared
    @State private var shelves: [LiveShelf] = []
    @State private var now = Date()
    /// A rebuild asked for while one runs off the main thread waits for it: cancelling would
    /// discard a slow build every time.
    @State private var isRebuilding = false
    @State private var rebuildAgain = false
    @State private var hasBuilt = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                ForEach(shownShelves) { shelf in
                    row(shelf)
                }
            }
            .padding(.bottom, 24)
        }
        .overlay {
            if shownShelves.isEmpty {
                ContentUnavailableView("Nothing On Right Now", systemImage: "tv",
                                       description: Text("Try the Guide to see what's coming up."))
            }
        }
        .onAppear(perform: rebuild)
        .onReceive(IOSLiveWhatsOnFeed.changes) { rebuild() }
        .onReceive(IOSLiveWhatsOnFeed.tick) { _ in rebuild() }
    }

    /// Stand-ins until the first rows land, or while an empty lineup still loads, so the rows land in place.
    private var shownShelves: [LiveShelf] {
        shelves.isEmpty && (!hasBuilt || store.isLoadingEPG || store.isLoadingChannels) ? LiveShelf.placeholders : shelves
    }

    private func rebuild() {
        guard !isRebuilding else {
            rebuildAgain = true
            return
        }
        isRebuilding = true
        let now = Date()
        Task {
            let built = await LiveTVDataStore.shared.whatsOnShelvesInBackground(sourceIdFilter: nil, now: now)
            let rows = built.filter { !$0.items.isEmpty }
            // An empty build a newer one replaces (made before the channels loaded) keeps what shows.
            if !rows.isEmpty || !rebuildAgain {
                self.now = now
                shelves = rows
                hasBuilt = true
            }
            isRebuilding = false
            if rebuildAgain {
                rebuildAgain = false
                rebuild()
            }
        }
    }

    private func row(_ shelf: LiveShelf) -> some View {
        IOSShelfRow(kind: .landscape, items: shelf.items) {
            IOSPlexShelfHeader(title: shelf.title)
        } tile: { item, width in
            IOSLiveCardButton(item: item, now: now, width: width, actions: actions)
        }
    }
}

/// A card and what a touch does: plays the channel, or tells about a programme still to come.
struct IOSLiveCardButton: View {
    let item: LiveCardItem
    let now: Date
    let width: CGFloat
    let actions: IOSLiveActions

    var body: some View {
        let card = IOSLiveCard(item: item, now: now, width: width)
        if item.isPlaceholder {
            card.redacted(reason: .placeholder).allowsHitTesting(false).accessibilityHidden(true)
        } else if item.kind == .recording {
            NavigationLink(value: IOSLiveRoute.recordings) { card }.buttonStyle(.plain)
        } else if let channel = item.channel {
            Button {
                if item.kind == .channel {
                    actions.play(channel)
                } else {
                    actions.details(LiveProgrammeSelection(channel: channel, program: item.program))
                }
            } label: { card }
            .buttonStyle(.plain)
            .contextMenu {
                IOSLiveMenuContent(sections: actions.menu(channel, item.program))
            } preview: {
                IOSLiveCardPreview(item: item, now: now)
            }
        }
    }
}

/// One 16:9 card: art (or the logo on a soft field), pills, progress, then two lines of text.
struct IOSLiveCard: View {
    let item: LiveCardItem
    let now: Date
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            IOSLiveCardArt(item: item, now: now)
                .frame(width: width, height: width * 9 / 16)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .tileHover(cornerRadius: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.text)
                    .lineLimit(1)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.secondaryText)
                    .lineLimit(1)
            }
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, detail].joined(separator: ", "))
        .accessibilityValue(accessibilityState)
        .accessibilityHint(item.kind == .channel ? String(localized: "Plays the channel") : "")
    }

    private var title: String {
        item.program?.displayTitle ?? item.recording?.title ?? item.channel?.name ?? ""
    }

    private var detail: String {
        if let channel = item.channel { return [channel.channelNumber.map(String.init), channel.plainName].compactMap(\.self).joined(separator: " · ") }
        return item.recording?.channelName ?? ""
    }

    private var accessibilityState: String {
        var parts: [String] = []
        if let program = item.program {
            if item.kind == .upcoming {
                parts.append(String(localized: "Starts \(LiveCardItem.startLabel(program, now: now))"))
            } else if program.isLiveAiring {
                parts.append(String(localized: "Live"))
            }
        }
        if item.setToRecord || item.recording?.status == .recording { parts.append(String(localized: "Recording")) }
        return parts.joined(separator: ", ")
    }
}

/// The card's picture with its pills and progress bar.
private struct IOSLiveCardArt: View {
    let item: LiveCardItem
    let now: Date

    private var program: UnifiedProgram? { item.program }

    var body: some View {
        IOSLiveArtwork(channel: item.channel, program: program, fallback: item.recording?.posterURL, showsLogo: ringed == nil)
            .overlay(alignment: .topTrailing) { pill.padding(8) }
            .overlay(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    if let ringed {
                        IOSChannelRing(station: Station(ringed), progress: program?.progress(at: now), size: 44)
                    }
                    if item.kind == .channel, let fraction = program?.progress(at: now) {
                        IOSProgressBar(fraction: fraction)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
    }

    /// The channel whose logo sits on the picture.
    private var ringed: UnifiedChannel? { item.kind == .recording || item.isPlaceholder ? nil : item.channel }

    @ViewBuilder
    private var pill: some View {
        switch item.kind {
        case .channel:
            if item.setToRecord {
                IOSLivePill(text: String(localized: "REC"), dot: true, style: .red)
            } else if program?.isLiveAiring == true {
                IOSLivePill(text: String(localized: "Live"), dot: false, style: .red)
            }
        case .upcoming:
            if let program {
                IOSLivePill(text: LiveCardItem.startLabel(program, now: now), dot: item.setToRecord, style: .glass)
            }
        case .recording:
            if let recording = item.recording {
                if recording.status == .recording {
                    IOSLivePill(text: String(localized: "REC"), dot: true, style: .red)
                } else {
                    IOSLivePill(text: recording.startTime.formatted(.dateTime.weekday().hour().minute()),
                                dot: true, style: .glass)
                }
            }
        }
    }
}

/// The long-press preview: the card larger, with the description.
private struct IOSLiveCardPreview: View {
    let item: LiveCardItem
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            IOSLiveCardArt(item: item, now: now)
                .frame(width: 340, height: 340 * 9 / 16)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.program?.displayTitle ?? item.channel?.name ?? "")
                    .font(.headline)
                if let program = item.program {
                    Text([program.timeRange, item.channel?.numberAndName].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let description = program.description, !description.isEmpty {
                        Text(description)
                            .font(.subheadline)
                            .lineLimit(4)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
        .frame(width: 340)
    }
}

/// Home's row of the viewer's channels (#623), and nothing while they have none.
struct IOSFavoriteChannelsRow: View {
    @StateObject private var model = FavoriteChannelCards()
    @Environment(\.openLiveTV) private var openLiveTV

    var body: some View {
        VStack(spacing: 0) {
            if !model.cards.isEmpty { row }
        }
        .task { await model.follow() }
    }

    private var row: some View {
        IOSLiveActionHost(channels: model.cards.compactMap(\.channel)) { actions in
            TimelineView(.everyMinute) { context in
                IOSShelfRow(kind: .landscape, items: model.cards) {
                    IOSLiveRowHeader(title: FavoriteChannelsRow.title, showAll: openLiveTV)
                } tile: { item, width in
                    IOSLiveCardButton(item: item, now: context.date, width: width, actions: actions)
                }
            }
        }
    }
}
