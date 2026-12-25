// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// One choice above the channels: a page of Live TV, or Sport, which is a screen of its own.
nonisolated enum LiveTVShortcut: Hashable {
    case page(LiveTVScope)
    case sport
}

/// What is offered side by side above the channels. The menu of folders reaches the other pages.
nonisolated enum LiveTVShortcuts {
    static func all(countries: [CountryLineup.Country], lists: [ChannelList], current: LiveTVScope) -> [LiveTVShortcut] {
        var all = scopes(countries: countries, lists: lists, current: current).map(LiveTVShortcut.page)
        all.insert(.sport, at: 1)
        return all
    }

    /// The viewer's channels, the countries most of them are from, all countries, what is on, then their lists.
    /// `current` is always there, or the page on screen would have no name.
    static func scopes(countries: [CountryLineup.Country], lists: [ChannelList], current: LiveTVScope,
                       homeCountries: [String] = CountryLineup.homeCountries()) -> [LiveTVScope] {
        let near = countries.filter { country in country.code.map { (homeCountries + CountryLineup.popular).contains($0) } ?? false }
        let usual = [.mine] + near.map { .country(id: $0.id) } + [.countries, .whatsOn] + lists.map { LiveTVScope.list(id: $0.id) }
        guard !usual.contains(current) else { return usual }
        return [.mine, current] + usual.dropFirst()
    }
}
