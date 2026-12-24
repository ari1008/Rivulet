// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Finds an event's channels without the TV guide: by the broadcaster its source announces, and by
/// the channels a panel opens for one event and names after it ("ESPN+ 12: Tulane vs Wyoming").
nonisolated struct EventChannels: Sendable {
    /// A name written for one event says nothing of another day.
    private static let slotReach: TimeInterval = 18 * 3600

    private struct Slot: Sendable {
        let channel: UnifiedChannel
        let text: String
    }

    private let slots: [Slot]
    /// Best picture of each American station. The sources only announce American broadcasters.
    private let american: [String: UnifiedChannel]
    /// The same for the channels whose country nothing tells.
    private let unmarked: [String: UnifiedChannel]

    init(channels: [UnifiedChannel]) {
        var slots: [Slot] = []
        var american: [String: (channel: UnifiedChannel, quality: Int)] = [:]
        var unmarked = american
        for channel in channels {
            if let slot = Self.slot(channel) { slots.append(slot) }
            guard CountryLineup.isStation(channel) else { continue }
            let name = ChannelName(channel), quality = name.quality?.rawValue ?? -1
            guard !name.station.isEmpty else { continue }
            let key = Self.order.key(of: name.station)
            switch ChannelName.country(of: channel) {
            case "us": if quality > american[key]?.quality ?? -2 { american[key] = (channel, quality) }
            case nil: if quality > unmarked[key]?.quality ?? -2 { unmarked[key] = (channel, quality) }
            default: break
            }
        }
        self.slots = slots
        self.american = american.mapValues(\.channel)
        self.unmarked = unmarked.mapValues(\.channel)
    }

    /// Channels by event id, less the stations `known` already has.
    func broadcasts(of events: [SportEvent], besides known: [String: [Broadcast]], now: Date) -> [String: [Broadcast]] {
        var found: [String: [Broadcast]] = [:]
        for event in events {
            var stations = Set((known[event.id] ?? []).map { Self.station($0.channel) })
            let named = slots(naming: event, now: now).map { ($0, Broadcast.Origin.channelName) }
            let announced = event.networks.compactMap(channel(of:)).map { ($0, Broadcast.Origin.announced) }
            let shown = (named + announced).filter { stations.insert(Self.station($0.0)).inserted }
            guard event.hasTime, !shown.isEmpty else { continue }
            found[event.id] = shown.map { Broadcast(event, on: $0.0, origin: $0.1) }
        }
        return found
    }

    /// The channel that carries a broadcaster, as the source writes it: "ESPN2", "USA Net", "FS1".
    func channel(of network: String) -> UnifiedChannel? {
        let key = Self.order.key(of: ChannelName(network).station)
        return american[key] ?? unmarked[key]
    }

    private static let order = CountryChannelOrder(country: "us")

    private static func station(_ channel: UnifiedChannel) -> String {
        let name = ChannelName(channel)
        return "\(name.station)|\(ChannelName.country(of: channel) ?? "")"
    }

    // MARK: Event channels

    private static let versus = PhraseSet(["vs", "v", "at"])

    private static func slot(_ channel: UnifiedChannel) -> Slot? {
        let name = TeamNames.searchable(channel.providerName)
        guard versus.appears(in: name) || channel.providerName.contains("@"),
              BroadcastLanguage(channel: channel) != .other else { return nil }
        return Slot(channel: channel, text: name + TeamNames.searchable(channel.groupTitle ?? ""))
    }

    private func slots(naming event: SportEvent, now: Date) -> [UnifiedChannel] {
        guard abs(event.start.timeIntervalSince(now)) < Self.slotReach, let names = MatchNames(event) else { return [] }
        return slots.filter { names.appear(in: $0.text) }.map(\.channel)
    }
}

/// Recognizes one match in a text: both teams, and no other sport they also play.
nonisolated struct MatchNames: Sendable {
    let home: TeamNames
    private let away: TeamNames
    private let ownWords: PhraseSet
    private let otherWords: PhraseSet

    /// Nil for a race, which has no sides.
    init?(_ event: SportEvent) {
        guard let competition = event.competition, let home = event.home, let away = event.away else { return nil }
        self.home = TeamNames(home.team)
        self.away = TeamNames(away.team)
        let sport = competition.sport
        ownWords = PhraseSet(sport.guideWords + competition.guideWords)
        var others = Sport.allCases.filter { $0 != sport }.flatMap(\.guideWords)
        // American listings call their own game "football" too: "Bowl Football: Tulane vs. Wyoming".
        if sport == .americanFootball { others.removeAll { $0 == "football" } }
        otherWords = PhraseSet(others)
    }

    /// `text` comes from `TeamNames.searchable`.
    func appear(in text: String) -> Bool {
        // "Handball : PSG - Nantes" is not the football match of the same evening.
        home.appear(in: text) && away.appear(in: text) && (ownWords.appears(in: text) || !otherWords.appears(in: text))
    }
}

extension Broadcast {
    /// An event on a channel whose guide does not list it: the hours are the event's own.
    nonisolated init(_ event: SportEvent, on channel: UnifiedChannel, origin: Origin) {
        let length = event.competition?.sport.usualLength ?? 2 * 3600
        let program = UnifiedProgram(id: "\(channel.id):\(event.id)", channelId: channel.id, title: event.name,
                                     subtitle: event.competition?.name, startTime: event.start,
                                     endTime: event.start.addingTimeInterval(length))
        self.init(channel: channel, program: program, language: BroadcastLanguage(channel: channel) ?? .english, origin: origin)
    }
}

private extension Sport {
    /// From the start to the end of the broadcast, breaks included.
    nonisolated var usualLength: TimeInterval {
        switch self {
        case .americanFootball: 3.75 * 3600
        case .basketball: 2.75 * 3600
        case .tennis, .motorsport: 3 * 3600
        case .football, .rugby, .handball: 2.25 * 3600
        }
    }
}
