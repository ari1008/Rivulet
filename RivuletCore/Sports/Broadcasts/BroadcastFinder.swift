// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation
import NaturalLanguage

/// The commentary language of a channel, as far as its name or guide tells.
nonisolated enum BroadcastLanguage: Int, Comparable, Codable, Sendable {
    case french, english, other

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The country marked on the name, the folder or the guide id; failing that, the language
    /// the programme is described in. Nil when nothing tells.
    init?(channel: UnifiedChannel, program: UnifiedProgram) {
        if let known = Self(channel: channel) { self = known; return }
        guard let text = program.description, text.count > 20 else { return nil }
        switch NLLanguageRecognizer.dominantLanguage(for: text) {
        case .french: self = .french
        case .english: self = .english
        case .some: self = .other
        case nil: return nil
        }
    }

    init?(channel: UnifiedChannel) {
        let country = ChannelName(channel).country
            ?? channel.groupTitle.flatMap { ChannelName($0).country }
            ?? channel.tvgId.flatMap(ChannelName.country(ofGuideId:))
        switch country {
        case "fr", "be", "ch": self = .french
        case "gb", "us", "ie", "au", "ca": self = .english
        case .some: self = .other
        case nil: return nil
        }
    }
}

/// A channel showing an event.
nonisolated struct Broadcast: Hashable, Identifiable, Sendable {
    let channel: UnifiedChannel
    let program: UnifiedProgram
    let language: BroadcastLanguage?
    var id: String { channel.id }
}

extension [Broadcast] {
    /// Without the programmes that are over. All of them when none is left: a match can outlast its listing.
    nonisolated func worthWatching(at now: Date) -> [Broadcast] {
        let left = filter { $0.program.endTime > now }
        return left.isEmpty ? self : left
    }
}

/// Finds which channels show an event, from the titles and descriptions in the TV guide.
nonisolated struct BroadcastFinder: Sendable {
    private struct Airing: Sendable {
        let channel: UnifiedChannel
        let program: UnifiedProgram
        let text: String
    }

    private let airings: [Airing]
    /// Where each word is said, so an event only meets the airings that name it.
    private let positions: [Substring: [Int]]

    /// Reads each station once: "beIN 1 FHD", "HD" and "4K" show the same thing, so the best picture stands for all.
    /// Channels known to speak neither French nor English are left out: they are half of a big lineup.
    init(channels: [UnifiedChannel], guide: [String: [UnifiedProgram]], during span: DateInterval) {
        var stations: [String: (channel: UnifiedChannel, quality: Int)] = [:]
        for channel in channels where guide[channel.id]?.isEmpty == false && BroadcastLanguage(channel: channel) != .other {
            let name = ChannelName(channel)
            let key = "\(name.station)|\(name.country ?? "")"
            let quality = name.quality?.rawValue ?? -1
            if let known = stations[key], known.quality >= quality { continue }
            stations[key] = (channel, quality)
        }
        let airings = stations.values.flatMap { station -> [Airing] in
            (guide[station.channel.id] ?? [])
                .filter { $0.endTime > span.start && $0.startTime < span.end }
                .compactMap { program in
                    let text = Self.searchableText(of: program)
                    guard !Self.replayWords.appears(in: text) else { return nil }
                    return Airing(channel: station.channel, program: program, text: text)
                }
        }
        var positions: [Substring: [Int]] = [:]
        for (index, airing) in airings.enumerated() {
            for word in airing.text.split(separator: " ") where positions[word]?.last != index {
                positions[word, default: []].append(index)
            }
        }
        (self.airings, self.positions) = (airings, positions)
    }

    /// A description only counts under a title that announces sport: the news also names teams.
    private static func searchableText(of program: UnifiedProgram) -> String {
        let heading = TeamNames.searchable([program.title, program.subtitle, program.category].compactMap(\.self).joined(separator: " "))
        guard let description = program.description, sportWords.appears(in: heading) else { return heading }
        return heading + TeamNames.searchable(GameMatcher.leadSentence(description))
    }

    private static let sportWords = PhraseSet(Sport.allCases.flatMap(\.guideWords) + Competition.all.flatMap(\.guideWords)
        + ["sport", "sports", "match", "live", "direct"])

    /// Channels by event id: French first, then English, then the rest.
    func broadcasts(of events: [SportEvent]) -> [String: [Broadcast]] {
        var found: [String: [Broadcast]] = [:]
        for event in events {
            guard let competition = event.competition else { continue }
            let shown = airings(naming: event, in: competition).filter { Self.isOn($0.program, at: event) }.map(broadcast)
            if !shown.isEmpty { found[event.id] = Self.ordered(shown) }
        }
        return found
    }

    /// The airings of a competition no source lists, as events of their own.
    func airings(of competition: Competition) -> [SportEvent] {
        let shown = airings(saying: PhraseSet(competition.guideWords))
        let byTime = Dictionary(grouping: shown) { "\(TeamNames.folded($0.program.title))|\($0.program.startTime.timeIntervalSince1970)" }
        return byTime.map { key, group in
            let program = group[0].program, now = Date()
            return SportEvent(id: "guide/\(competition.id)/\(key)", competitionId: competition.id, title: program.title, stage: program.subtitle,
                              start: program.startTime,
                              state: program.endTime <= now ? .finished : program.startTime <= now ? .live : .scheduled,
                              clock: nil, sides: [], isRace: true)
        }
        .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    private func broadcast(_ airing: Airing) -> Broadcast {
        Broadcast(channel: airing.channel, program: airing.program,
                  language: BroadcastLanguage(channel: airing.channel, program: airing.program))
    }

    private static func ordered(_ broadcasts: [Broadcast]) -> [Broadcast] {
        broadcasts.sorted {
            let (a, b) = ($0.language?.rawValue ?? 9, $1.language?.rawValue ?? 9)
            return a != b ? a < b : $0.channel.name.localizedStandardCompare($1.channel.name) == .orderedAscending
        }
    }

    // MARK: Matching

    private func airings(saying phrases: PhraseSet) -> [Airing] {
        Set(phrases.firstWords.flatMap { positions[$0] ?? [] }).sorted().map { airings[$0] }
            .filter { phrases.appears(in: $0.text) }
    }

    private func airings(naming event: SportEvent, in competition: Competition) -> [Airing] {
        guard let home = event.home, let away = event.away else { return airings(saying: PhraseSet(competition.guideWords)) }
        let awayNames = TeamNames(away.team)
        let ownWords = PhraseSet(competition.sport.guideWords + competition.guideWords)
        let otherWords = PhraseSet(Sport.allCases.filter { $0 != competition.sport }.flatMap(\.guideWords))
        return airings(saying: TeamNames(home.team).variants).filter {
            // "Handball : PSG - Nantes" is not the football match of the same evening.
            awayNames.appear(in: $0.text) && (ownWords.appears(in: $0.text) || !otherWords.appears(in: $0.text))
        }
    }

    /// Whether the programme is on when the event starts. A studio show may open well before kick-off.
    private static func isOn(_ program: UnifiedProgram, at event: SportEvent) -> Bool {
        guard event.hasTime else { return Calendar.current.isDate(program.startTime, inSameDayAs: event.start) }
        return program.startTime <= event.start.addingTimeInterval(20 * 60)
            && program.endTime > event.start.addingTimeInterval(20 * 60)
            && program.startTime > event.start.addingTimeInterval(-3 * 3600)
    }

    private static let replayWords = PhraseSet(["rediffusion", "rediff", "replay", "resume", "highlights", "best of"])
}
