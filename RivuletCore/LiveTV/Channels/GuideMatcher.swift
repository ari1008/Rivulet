// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Finds a playlist channel's listings in an XMLTV guide.
///
/// Each channel brings its names (tvg-id, tvg-name, name). They are tried, best first, as an
/// exact id, an id ignoring case, a display name ignoring accents and punctuation, and last as a
/// station: "FR: TF1 FHD" finds the guide's "TF1". A station from another country never matches.
nonisolated struct GuideMatcher: Sendable {
    private let ids: Set<String>
    private let idsIgnoringCase: [String: String]
    private let idsByName: [String: String]
    private let idsByStation: [String: [String]]
    /// By country and `CountryChannelOrder.key`, for stations two feeds name differently.
    private let idsByPlace: [String: [String]]

    init(channels: [String: XMLTVParser.ParsedXMLTVChannel], programmeIds: Set<String> = []) {
        let ids = Set(channels.keys).union(programmeIds)
        self.ids = ids
        idsIgnoringCase = Dictionary(ids.map { ($0.lowercased(), $0) }, uniquingKeysWith: min)

        // The first display name wins a clash with a later one, then the lower id.
        let named = channels.values.flatMap { channel in
            channel.allNames.enumerated().map { Entry(name: $0.element, rank: $0.offset, id: channel.id) }
        }
        func best(_ entries: [Entry]) -> [String] {
            var seen = Set<String>()
            return entries.sorted { ($0.rank, $0.id) < ($1.rank, $1.id) }.map(\.id).filter { seen.insert($0).inserted }
        }
        idsByName = Dictionary(grouping: named) { Self.normalize($0.name) }
            .filter { !$0.key.isEmpty }
            .compactMapValues { best($0).first }

        // Ids carry a station too ("LEquipe21.fr"), read after every display name.
        let stems = ids.map { Entry(name: Self.stem(of: $0), rank: .max, id: $0) }
        let plain = named.flatMap { entry in
            let country = ChannelName.country(ofGuideId: entry.id)
            let names = country.map { GuideName.plainNames(of: entry.name, in: $0) } ?? []
            return names.enumerated().map { Entry(name: $0.element, rank: Self.plainRank + $0.offset, id: entry.id) }
        }
        let stations = Dictionary(grouping: named + plain + stems) { ChannelName($0.name).station }.filter { !$0.key.isEmpty }
        idsByStation = stations.mapValues(best)

        var places: [String: [Entry]] = [:]
        for (station, entries) in stations {
            for entry in entries {
                let country = ChannelName.country(ofGuideId: entry.id) ?? ChannelName(entry.name).country
                for place in country.map({ [Self.place(station, in: $0)] }) ?? Self.places(of: station) {
                    places[place, default: []].append(entry)
                }
            }
        }
        idsByPlace = places.mapValues(best)
    }

    /// After the names as the guide writes them.
    private static let plainRank = 1_000

    /// One of a guide channel's names.
    private struct Entry {
        let name: String
        let rank: Int
        let id: String
    }

    private static func place(_ station: String, in country: String) -> String {
        "\(country)|\(CountryChannelOrder(country: country).key(of: station))"
    }

    /// Where a station belongs when its guide names no country: wherever a list knows it.
    private static func places(of station: String) -> [String] {
        CountryChannelOrder.countries.filter { CountryChannelOrder(country: $0).has(station) }.map { place(station, in: $0) }
    }

    /// Every guide id that could be this channel's, best first, without repeats.
    func guideIds(for names: [String]) -> [String] {
        let names = names.filter { !$0.isEmpty }
        let matches = names.filter(ids.contains)
            + names.compactMap { idsIgnoringCase[$0.lowercased()] }
            + names.compactMap { idsByName[Self.normalize($0)] }
            + stationMatches(names)
        var seen = Set<String>()
        return matches.filter { seen.insert($0).inserted }
    }

    private func stationMatches(_ names: [String]) -> [String] {
        let parsed = names.map(ChannelName.init)
        let country = parsed.lazy.compactMap(\.country).first ?? names.lazy.compactMap(ChannelName.country(ofGuideId:)).first
        return parsed.flatMap { name -> [String] in
            let found = idsByStation[name.station] ?? []
            guard let country else {
                // Without a country, one station name in several countries' guides is a guess.
                return Set(found.map(ChannelName.country(ofGuideId:))).count > 1 ? [] : found
            }
            let sameCountry = found.filter { ChannelName.country(ofGuideId: $0) == country }
            let samePlace = name.station.isEmpty ? [] : idsByPlace[Self.place(name.station, in: country)] ?? []
            return sameCountry + found.filter { ChannelName.country(ofGuideId: $0) == nil } + samePlace
        }
    }

    /// "TF1.fr" → "TF1".
    private static func stem(of id: String) -> String {
        guard ChannelName.country(ofGuideId: id) != nil, let dot = id.lastIndex(of: ".") else { return id }
        return String(id[..<dot])
    }

    static func normalize(_ value: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .unicodeScalars.filter(CharacterSet.alphanumerics.contains))
        return String(scalars)
    }
}

extension XMLTVParser.ParsedXMLTVChannel {
    nonisolated var allNames: [String] { displayNames.isEmpty ? [displayName] : displayNames }
}

extension XMLTVParser.ParseResult {
    /// The XMLTV channel each playlist channel's guide comes from, keyed by unified channel id.
    /// Guides declare channels they have no listings for, so the best match that has some wins.
    nonisolated func guideIds(for candidates: [String: [String]]) -> [String: String] {
        let matcher = GuideMatcher(channels: channels, programmeIds: Set(programs.keys))
        return candidates.compactMapValues { names in
            let ids = matcher.guideIds(for: names)
            return ids.first { programs[$0]?.isEmpty == false } ?? ids.first
        }
    }
}
