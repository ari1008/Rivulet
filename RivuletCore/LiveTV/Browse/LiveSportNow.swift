// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The channels with sport on now, for one row: a big lineup has thousands of them.
nonisolated enum LiveSportNow {
    /// The favorites first, then French, then English, then the rest, each in the lineup's order. A station with several
    /// copies, and a programme several channels show, appear once.
    static func channels(in channels: [UnifiedChannel], favorites: Set<String>, limit: Int,
                         isAllowed: (UnifiedChannel) -> Bool, current: (UnifiedChannel) -> UnifiedProgram?) -> [UnifiedChannel] {
        // A lineup has tens of thousands of channels, and few categories and folders.
        var genres: [String: LiveGenre?] = [:]
        func genre(_ label: String?) -> LiveGenre? {
            guard let label else { return nil }
            if let known = genres[label] { return known }
            let genre = LiveGenre.from(label)
            genres[label] = .some(genre)
            return genre
        }
        let found = channels.compactMap { channel -> (channel: UnifiedChannel, airing: ObjectIdentifier, rank: Int)? in
            guard let program = current(channel), (genre(program.category) ?? genre(channel.groupTitle)) == .sports,
                  program.isRealProgramme, CountryLineup.isStation(channel), isAllowed(channel) else { return nil }
            let language = BroadcastLanguage(channel: channel).map { $0.rawValue + 1 } ?? 4
            return (channel, program.detailsID, favorites.contains(channel.id) ? 0 : language)
        }
        var stations = Set<String>(), airings = Set<ObjectIdentifier>()
        let ranked = found.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element)
        var kept: [UnifiedChannel] = []
        for item in ranked where kept.count < limit {
            let name = ChannelName(item.channel)
            if stations.insert("\(name.country ?? "")|\(name.station)").inserted, airings.insert(item.airing).inserted {
                kept.append(item.channel)
            }
        }
        return kept
    }
}
