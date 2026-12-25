// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The viewer's own Live TV page: one programme on top, then rows.
nonisolated struct LiveHome: Equatable, Sendable {
    struct Row: Identifiable, Equatable, Sendable {
        enum Kind: Hashable, Sendable {
            /// The favorites, or a list or folder pinned to the page.
            case channels(LiveTVScope)
            case sport
            case tonight
        }

        let kind: Kind
        let title: String
        let items: [LiveCardItem]
        var id: Kind { kind }
    }

    let featured: FeaturedProgramme?
    let rows: [Row]
    /// When something shown ends or starts: the page is then out of date.
    let expires: Date

    /// A row leads to its whole list, so it need not hold a folder of a thousand channels.
    static let rowLimit = 30

    /// What the page is made from.
    struct Input: Sendable {
        var catalog: ChannelCatalog
        var epg: [String: [UnifiedProgram]]
        var favoriteIds: [String] = []
        var unfavoritedIds: Set<String> = []
        var recentChannelIds: [String] = []
        var lists: [ChannelList] = []
        var pins: [PinnedCollection] = []
        var match: LiveMatch?
        /// Folders behind a code, open for now or not.
        var lockedFolders: Set<ChannelFolder> = []
        /// What the adult lock hides once shut.
        var adults = AdultShield(isUp: true)
        var recordings: [LiveTVScheduledRecording] = []
    }

    @concurrent static func buildInBackground(_ input: Input, now: Date) async -> LiveHome { LiveHome(input, now: now) }

    init(_ input: Input, now: Date, calendar: Calendar = .current) {
        func current(_ channel: UnifiedChannel) -> UnifiedProgram? { input.epg[channel.id]?.first { $0.isAiring(at: now) } }
        // Neither a locked channel nor an adult one is put forward, even while its lock is open.
        var adultTitles: [String: Bool] = [:]
        func isAllowed(_ channel: UnifiedChannel) -> Bool {
            guard !input.lockedFolders.holds(channel), !input.adults.hides(channel) else { return false }
            guard let title = channel.groupTitle else { return true }
            let isAdult = adultTitles[title] ?? AdultContent.isNamed(title)
            adultTitles[title] = isAdult
            return !isAdult
        }

        let favorites = LiveTVDataStore.favorites(in: input.catalog.channels, order: input.favoriteIds, unfavorited: input.unfavoritedIds)
        let sections = LiveTVPage.sections(for: .mine, catalog: input.catalog, favorites: favorites, lists: input.lists, pins: input.pins)
        var rows = sections.map { section in
            Row(kind: .channels(section.scope), title: section.title ?? "", items: section.channels.prefix(Self.rowLimit).map {
                .channel($0, program: current($0), section: "\(section.scope)")
            })
        }

        let sport = LiveSportNow.channels(in: input.catalog.channels, favorites: Set(favorites.map(\.id)), limit: Self.rowLimit,
                                          isAllowed: isAllowed, current: current)
        rows.append(Row(kind: .sport, title: String(localized: "Live Sport"), items: sport.map {
            .channel($0, program: current($0), section: "sport")
        }))
        let own = sections.flatMap(\.channels).prefix(60).filter(isAllowed)
        rows.append(Row(kind: .tonight, title: String(localized: "Tonight"), items: TonightOnTV.programmes(
            on: Array(own), epg: input.epg, now: now, calendar: calendar).map { .upcoming($0.program, on: $0.channel, section: "tonight") }))

        self.rows = rows.map { Row(kind: $0.kind, title: $0.title, items: $0.items.uniquedById().markingRecordings(input.recordings)) }
            .filter { !$0.items.isEmpty }
        featured = FeaturedProgramme.pick(match: input.match, recent: input.catalog.channels(withIds: input.recentChannelIds),
                                          favorites: favorites, isAllowed: isAllowed, current: current)
        let shown = self.rows.flatMap(\.items).compactMap(\.program) + [featured?.program].compactMap(\.self)
        expires = shown.flatMap { [$0.startTime, $0.endTime] }.filter { $0 > now }.min() ?? .distantFuture
    }
}
