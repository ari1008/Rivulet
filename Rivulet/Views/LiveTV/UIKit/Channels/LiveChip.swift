// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// One chip above the channels: a page of them, or a screen of its own.
nonisolated enum LiveChip: Hashable, Sendable {
    case page(LiveTVScope)
    case sport
    /// Countries, folders and lists, all of them.
    case channels
    case whatsOn
    case guide
    case recordings

    /// The pages that iPhone and iPad offer, then the screens only the Apple TV reaches from here.
    static func all(countries: [CountryLineup.Country], lists: [ChannelList], current: LiveTVScope, hasRecordings: Bool) -> [LiveChip] {
        LiveTVShortcuts.all(countries: countries, lists: lists, current: current).map { shortcut in
            switch shortcut {
            case .sport: .sport
            case .page(.countries): .channels
            case .page(.whatsOn): .whatsOn
            case .page(let scope): .page(scope)
            }
        } + [.guide] + (hasRecordings ? [.recordings] : [])
    }

    /// Where to start while the viewer has no channel of their own: their country, else every channel.
    static func firstPage(countries: [CountryLineup.Country]) -> LiveTVScope {
        LiveTVShortcuts.scopes(countries: countries, lists: [], current: .mine)
            .first { if case .country = $0 { true } else { false } } ?? .allChannels
    }

    @MainActor func title(lineup: CountryLineup?) -> String {
        switch self {
        case .page(let scope): scope.title(lineup: lineup)
        case .sport: String(localized: "Sport")
        case .channels: String(localized: "Countries and Folders")
        case .whatsOn: LiveTVScope.whatsOn.title(lineup: lineup)
        case .guide: String(localized: "Guide")
        case .recordings: String(localized: "Recordings")
        }
    }
}
