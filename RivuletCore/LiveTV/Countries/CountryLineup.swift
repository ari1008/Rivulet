// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// One station of a country, whatever number of copies the playlists hold.
nonisolated struct Station: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    /// Best picture first; never empty.
    let copies: [UnifiedChannel]

    /// The logos its copies come with, the likeliest first: some lead nowhere, and some are not the station's.
    let logos: [URL]

    var channel: UnifiedChannel { copies[0] }
}

/// The channels of every source by country, each station once, in the order its viewers know.
nonisolated struct CountryLineup: Sendable {
    struct Country: Identifiable, Sendable {
        /// Lowercased ISO code; nil gathers the channels whose country nothing tells.
        let code: String?
        let stations: [Station]
        var id: String { code ?? "" }

        var title: String { code.map { CountryLineup.name(of: $0) } ?? String(localized: "Other Channels") }

        /// Two regional indicator letters draw a flag.
        var flag: String? {
            guard let code else { return nil }
            let letters = code.uppercased().unicodeScalars.compactMap { Unicode.Scalar(0x1F1E6 + $0.value - 65) }
            return String(String.UnicodeScalarView(letters))
        }
    }

    let countries: [Country]

    /// The countries most viewers look for besides their own.
    private static let popular = ["gb", "us"]

    /// `home` are the viewer's own countries, shown first, then the popular ones. The others follow by name, the unknown last.
    init(channels: [UnifiedChannel], home: [String] = Self.homeCountries(), locale: Locale = .current) {
        let first = home + Self.popular
        var folders: [String: String?] = [:]
        var drafts: [String?: Draft] = [:]
        for channel in channels where Self.isStation(channel) {
            let folder = channel.groupTitle ?? ""
            // A lineup has tens of thousands of channels in a few hundred folders.
            let filed = folders[folder] ?? ChannelName.country(ofFolder: folder)
            folders[folder] = .some(filed)
            let country = filed ?? ChannelName(channel.providerName).country ?? channel.tvgId.flatMap(ChannelName.country(ofGuideId:))
            drafts[country, default: Draft(country: country)].add(channel)
        }
        let byName = drafts.values.map { draft in
            (country: Country(code: draft.country, stations: draft.stations),
             rank: draft.country.map { first.firstIndex(of: $0) ?? first.count } ?? .max,
             name: draft.country.map { Self.name(of: $0, in: locale) } ?? "")
        }
        countries = byName.sorted {
            $0.rank != $1.rank ? $0.rank < $1.rank : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }.map(\.country)
    }

    /// The best copy of each station in this channel's country, in order. Nil for a channel that heads no station.
    func stations(around channel: UnifiedChannel) -> [UnifiedChannel]? {
        countries.lazy.map { $0.stations.map(\.channel) }.first { $0.contains { $0.id == channel.id } }
    }

    static func name(of country: String, in locale: Locale = .current) -> String {
        locale.localizedString(forRegionCode: country) ?? country.uppercased()
    }

    /// The device's region, then the one its language comes from: "fr" is France.
    static func homeCountries(_ locale: Locale = .current) -> [String] {
        let spoken = locale.language.languageCode.map { Locale.Language(identifier: $0.identifier).maximalIdentifier }
        return [locale.region, spoken.flatMap { Locale.Language(identifier: $0).region }].compactMap { $0?.identifier.lowercased() }
    }

    // MARK: Building

    /// One-off events, round-the-clock reruns and the headings panels slip among their channels are no stations.
    private static func isStation(_ channel: UnifiedChannel) -> Bool {
        let texts = [channel.providerName, channel.groupTitle ?? ""]
        return !channel.providerName.contains("##")
            && !texts.contains { $0.contains("PPV") || $0.contains("24/7") || $0.contains("REPLAY") }
    }

    private struct Draft {
        let country: String?
        private let order: CountryChannelOrder
        private var copies: [String: [(channel: UnifiedChannel, quality: Int)]] = [:]
        /// Stations in the order the provider lists them, with their place in the country's own order.
        private var found: [(key: String, name: String, rank: Int)] = []

        init(country: String?) {
            self.country = country
            order = CountryChannelOrder(country: country)
        }

        mutating func add(_ channel: UnifiedChannel) {
            let title = ChannelName.title(of: channel.providerName)
            let station = ChannelName(title).station
            guard !station.isEmpty else { return }
            let place = order.place(of: station)
            // Two names of one place are one station.
            let key = place.map { "#\($0.rank)" } ?? station
            if copies[key] == nil { found.append((key, place?.name ?? title, place?.rank ?? .max)) }
            copies[key, default: []].append((channel, ChannelName(channel.providerName).quality?.rawValue ?? -1))
        }

        var stations: [Station] {
            let logos = copies.mapValues { copies in
                Dictionary(copies.compactMap(\.channel.logoURL).map { ($0, 1) }, uniquingKeysWith: +)
            }
            // A panel gives a whole folder one picture, "4K" for one: the more stations share it, the less it is a logo.
            let sharing = Dictionary(logos.values.flatMap(\.keys).map { ($0, 1) }, uniquingKeysWith: +)
            return found.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map { _, entry in
                let best = (copies[entry.key] ?? []).enumerated()
                    .sorted { ($1.element.quality, $0.offset) < ($0.element.quality, $1.offset) }
                    .map(\.element.channel)
                let ranked = (logos[entry.key] ?? [:]).sorted { a, b in
                    let (shared, other) = (sharing[a.key] ?? 1, sharing[b.key] ?? 1)
                    if shared != other { return shared < other }
                    return a.value != b.value ? a.value > b.value : a.key.absoluteString < b.key.absoluteString
                }
                return Station(id: "\(country ?? "")|\(entry.key)", name: best.first { $0.isRenamed }?.name ?? entry.name, copies: best, logos: ranked.map(\.key))
            }
        }
    }
}
