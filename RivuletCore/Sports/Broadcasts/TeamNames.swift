// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// The names a TV guide may give a team, French spellings included.
nonisolated struct TeamNames: Sendable {
    let variants: PhraseSet

    init(_ team: SportTeam) {
        let names = [team.name, team.shortName].map(Self.folded)
        let bare = names.map(Self.withoutClubWords).filter { $0.count > 3 && !Self.ambiguous.contains($0) }
        let known = (names + bare).flatMap { Self.aliases[$0] ?? [] }
        variants = PhraseSet((names + bare + known).filter { $0.count > 1 })
    }

    /// `text` comes from `searchable`.
    func appear(in text: String) -> Bool { variants.appears(in: text) }

    /// Folded and padded, so a search for " lens " finds whole words only.
    static func searchable(_ text: String) -> String { " \(folded(text)) " }

    /// Lowercased words without accents or punctuation.
    static func folded(_ text: String) -> String {
        foldedPlain(text) ?? text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    /// The same for text without accents, many times faster: a guide holds hundreds of thousands of titles.
    private static func foldedPlain(_ text: String) -> String? {
        var words: [UInt8] = []
        words.reserveCapacity(text.utf8.count)
        var isBetweenWords = false
        for byte in text.utf8 {
            guard byte < 0x80 else { return nil }
            switch byte {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"):
                if isBetweenWords, !words.isEmpty { words.append(UInt8(ascii: " ")) }
                isBetweenWords = false
                words.append(byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte)
            default: isBetweenWords = true
            }
        }
        return String(decoding: words, as: UTF8.self)
    }

    private static func withoutClubWords(_ name: String) -> String {
        name.split(separator: " ").filter { !clubWords.contains(String($0)) }.joined(separator: " ")
    }

    private static let clubWords: Set<String> = [
        "fc", "cf", "ac", "as", "sc", "afc", "cfc", "bc", "cd", "ud", "rc", "rcd", "ca", "ssc", "ogc", "sco", "aj", "vfb", "vfl", "tsg", "fk", "sk", "bk",
        "hb", "hbc", "handball", "basket", "basketball", "ball", "club", "de", "the",
    ]

    /// What is left of "Paris FC" also names another club.
    private static let ambiguous: Set<String> = ["paris", "madrid", "milan", "manchester", "london", "real", "stade", "sporting", "united", "city"]

    /// Folded source name to what French guides write.
    private static let aliases: [String: [String]] = [
        "paris saint germain": ["psg", "paris sg", "paris st germain"], "marseille": ["om", "olympique de marseille"],
        "lyon": ["ol", "olympique lyonnais"], "lille": ["losc"], "stade rennais": ["rennes"], "stade de reims": ["reims"],
        "saint etienne": ["st etienne", "asse"], "brest": ["stade brestois"], "auxerre": ["aja"],
        "barcelona": ["barcelone", "barca"], "atletico madrid": ["atletico"], "sevilla": ["seville"], "valencia": ["valence"],
        "real sociedad": ["sociedad"], "athletic club": ["bilbao", "athletic bilbao"], "mallorca": ["majorque"], "girona": ["gerone"],
        "internazionale": ["inter", "inter milan"], "ac milan": ["milan ac", "milan"], "napoli": ["naples"], "as roma": ["rome", "as rome"],
        "juventus": ["juve", "juventus turin"], "atalanta": ["atalanta bergame"], "fiorentina": ["florence"], "bologna": ["bologne"],
        "torino": ["torino fc"], "genoa": ["genes"], "como": ["come"], "venezia": ["venise"],
        "bayern munich": ["bayern"], "borussia dortmund": ["dortmund"], "bayer leverkusen": ["leverkusen"], "cologne": ["fc cologne", "koln"],
        "borussia monchengladbach": ["monchengladbach", "m gladbach"], "mainz": ["mayence"], "sc freiburg": ["fribourg"], "freiburg": ["fribourg"],
        "eintracht frankfurt": ["francfort", "eintracht francfort"], "vfb stuttgart": ["stuttgart"], "rb leipzig": ["leipzig"],
        "manchester united": ["man united", "man utd"], "manchester city": ["man city"], "tottenham hotspur": ["tottenham", "spurs"],
        "wolverhampton wanderers": ["wolverhampton", "wolves"], "west ham united": ["west ham"], "newcastle united": ["newcastle"],
        "nottingham forest": ["nottingham"], "brighton hove albion": ["brighton"], "leeds united": ["leeds"],
        "sporting cp": ["sporting portugal", "sporting lisbonne", "sporting"], "benfica": ["benfica lisbonne"], "porto": ["fc porto"],
        "ajax amsterdam": ["ajax"], "psv eindhoven": ["psv", "eindhoven"], "feyenoord rotterdam": ["feyenoord"],
        "club brugge": ["bruges", "fc bruges"], "anderlecht": ["rsc anderlecht"], "union st gilloise": ["union saint gilloise"],
        "red star belgrade": ["etoile rouge", "etoile rouge de belgrade"], "slavia prague": ["slavia"], "sparta prague": ["sparta"],
        "olympiacos": ["olympiakos", "le piree"], "olympiacos piraeus": ["olympiakos", "le piree"], "f c kobenhavn": ["copenhague"],
        "stade toulousain": ["toulouse"], "racing 92": ["racing", "racing metro"], "stade francais paris": ["stade francais"],
        "bordeaux begles": ["ubb", "bordeaux"], "union bordeaux begles": ["ubb", "bordeaux", "bordeaux begles"],
        "clermont auvergne": ["clermont", "asm"], "stade rochelais": ["la rochelle"], "castres olympique": ["castres"],
        "aviron bayonnais": ["bayonne"], "rc toulonnais": ["toulon"], "montpellier herault": ["montpellier"], "section paloise": ["pau"],
        "ldlc asvel villeurbanne": ["asvel", "villeurbanne"], "asvel lyon villeurbanne": ["asvel", "villeurbanne"], "asvel": ["villeurbanne"],
        "as monaco basket": ["monaco"], "fc barcelona": ["barcelone", "barca"], "fenerbahce": ["fener"],
        "england": ["angleterre"], "scotland": ["ecosse"], "wales": ["pays de galles", "galles"], "ireland": ["irlande"], "italy": ["italie"],
        "spain": ["espagne"], "germany": ["allemagne"], "belgium": ["belgique"], "netherlands": ["pays bas"],
    ]
}
