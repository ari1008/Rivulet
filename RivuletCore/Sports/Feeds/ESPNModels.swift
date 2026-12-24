// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// ESPN's JSON, only the fields used.
nonisolated enum ESPN {
    /// A list where an element that does not decode is dropped, not the whole answer.
    struct Lenient<Element: Decodable & Sendable>: Decodable, Sendable {
        let elements: [Element]
        private struct Skipped: Decodable {}

        init(from decoder: Decoder) throws {
            var container = try decoder.unkeyedContainer()
            var elements: [Element] = []
            while !container.isAtEnd {
                if let element = try? container.decode(Element.self) { elements.append(element) }
                else { _ = try container.decode(Skipped.self) }
            }
            self.elements = elements
        }
    }

    struct Board: Decodable, Sendable { let events: Lenient<Event> }

    struct Event: Decodable, Sendable {
        let id: String
        let date: String?
        let name: String?
        let shortName: String?
        let league: League?
        let status: Status?
        private let matches: Lenient<Competition>?
        let groupings: Lenient<Grouping>?
        var competitions: Lenient<Competition> { matches ?? .init(elements: []) }

        enum CodingKeys: String, CodingKey {
            case id, date, name, shortName, league, status, groupings
            case matches = "competitions"
        }
    }

    struct League: Decodable, Sendable { let slug: String; let name: String? }
    struct Grouping: Decodable, Sendable {
        struct Name: Decodable, Sendable { let displayName: String? }
        let grouping: Name?
        let competitions: Lenient<Competition>
    }

    struct Competition: Decodable, Sendable {
        struct Kind: Decodable, Sendable { let abbreviation: String? }
        let id: String?
        let date: String?
        let timeValid: Bool?
        let type: Kind?
        let status: Status?
        let competitors: Lenient<Competitor>
        let broadcasts: Networks?
        let geoBroadcasts: Networks?
    }

    /// Who shows a match: `{"names": ["ESPN"]}` in one list, `{"media": {"shortName": "ESPN"}}` in the other.
    /// Never fails, so an unexpected shape costs the channels and not the match.
    struct Networks: Decodable, Sendable {
        let names: [String]

        private struct Entry: Decodable, Sendable {
            struct Media: Decodable, Sendable { let shortName: String? }
            let names: [String]?
            let media: Media?
        }

        init(from decoder: Decoder) throws {
            let entries = (try? Lenient<Entry>(from: decoder))?.elements ?? []
            names = entries.flatMap { ($0.names ?? []) + [$0.media?.shortName].compactMap(\.self) }
        }
    }

    struct Status: Decodable, Sendable { let displayClock: String?; let period: Int?; let type: StatusType? }
    struct StatusType: Decodable, Sendable { let name: String?; let state: String?; let shortDetail: String? }

    struct Competitor: Decodable, Sendable {
        let id: String?
        let homeAway: String?
        let winner: Bool?
        let score: Score?
        let linescores: Lenient<Score>?
        let team: Team?
        let athlete: Athlete?
    }

    /// "2" on a scoreboard, `{"displayValue": "2"}` in a schedule, `{"value": 6}` for a set.
    struct Score: Decodable, Sendable {
        let text: String?
        private enum CodingKeys: String, CodingKey { case displayValue, value }

        init(from decoder: Decoder) throws {
            if let text = try? decoder.singleValueContainer().decode(String.self) { self.text = text; return }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            text = try container.decodeIfPresent(String.self, forKey: .displayValue)
                ?? container.decodeIfPresent(Double.self, forKey: .value).map { String(Int($0)) }
        }
    }

    struct Image: Decodable, Sendable { let href: String? }
    struct Team: Decodable, Sendable {
        let id: String?
        let name: String?
        let displayName: String?
        let shortDisplayName: String?
        let abbreviation: String?
        let color: String?
        let logo: String?
        let logos: Lenient<Image>?
    }
    struct Athlete: Decodable, Sendable { let id: String?; let displayName: String?; let shortName: String?; let flag: Image? }

    struct TeamList: Decodable, Sendable {
        struct Sport: Decodable, Sendable { let leagues: [League] }
        struct League: Decodable, Sendable { let teams: [Entry] }
        struct Entry: Decodable, Sendable { let team: Team }
        let sports: [Sport]
    }

    struct Standings: Decodable, Sendable {
        struct Group: Decodable, Sendable { let name: String?; let standings: Table? }
        struct Table: Decodable, Sendable { let entries: Lenient<Entry> }
        struct Entry: Decodable, Sendable { let team: Team?; let athlete: Athlete?; let stats: Lenient<Stat> }
        struct Stat: Decodable, Sendable { let type: String?; let displayValue: String? }
        let children: Lenient<Group>?
    }

    struct Summary: Decodable, Sendable {
        let keyEvents: Lenient<Play>?
        let boxscore: Box?
    }
    struct Box: Decodable, Sendable { let teams: Lenient<BoxTeam>? }
    struct BoxTeam: Decodable, Sendable {
        struct Figure: Decodable, Sendable { let name: String?; let displayValue: String? }
        let team: Team?
        let statistics: Lenient<Figure>?
    }
    struct Play: Decodable, Sendable {
        struct Kind: Decodable, Sendable { let type: String? }
        struct Clock: Decodable, Sendable { let displayValue: String? }
        struct Participant: Decodable, Sendable { let athlete: Athlete? }
        let id: String?
        let type: Kind?
        let clock: Clock?
        let team: Team?
        let scoringPlay: Bool?
        let shootout: Bool?
        let participants: Lenient<Participant>?
    }
}

extension ESPN.Lenient { nonisolated init(elements: [Element]) { self.elements = elements } }
