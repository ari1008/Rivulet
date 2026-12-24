// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Picture quality a playlist writes in a channel's name.
nonisolated enum ChannelQuality: Int, Comparable, CaseIterable, Sendable {
    case sd, hd, fullHD, ultraHD

    var label: String {
        switch self {
        case .sd: "SD"
        case .hd: "HD"
        case .fullHD: "FHD"
        case .ultraHD: "4K"
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// A playlist channel name taken apart: "FR: TF1 FHD" is the station `tf1`, from France, in Full HD.
/// Panels repeat one station under many names, in several folders; `station` is what they share.
nonisolated struct ChannelName: Hashable, Sendable {
    /// Lowercased letters and digits, without country, quality or accents. "+" is kept as "plus",
    /// so "TF1 +1" is not TF1 and "Ligue 1+" is not "Ligue 1".
    let station: String
    /// ISO country code, lowercased, when the name carries one.
    let country: String?
    let quality: ChannelQuality?

    init(_ raw: String) {
        // Compatibility mapping turns the superscript "ᴴᴰ" panels like into "HD".
        let text = raw.precomposedStringWithCompatibilityMapping
        let (prefix, rest) = Self.splitCountryPrefix(text)
        var country = prefix
        var quality: ChannelQuality?
        var station: [String] = []
        for (index, word) in Self.words(in: String(rest)).enumerated() {
            // The first word always belongs to the station, so "HD1" or a channel named "4K" keeps a name.
            if index > 0, let found = Self.qualities[word] {
                quality = max(quality ?? found, found)
            } else if index > 0, Self.encodings.contains(word) {
                continue
            } else {
                station.append(Self.spellings[word] ?? word)
            }
        }
        if country == nil, station.count > 1, let code = station.last.flatMap({ Self.suffixCountries[$0] }) {
            country = code
            station.removeLast()
        }
        let joined = station.joined()
        self.station = Self.aliases[joined] ?? joined
        self.country = country
        self.quality = quality
    }

    /// The name of a playlist channel, read with the help of the folder it sits in.
    init(_ channel: UnifiedChannel) {
        self.init(Self.resolvingLabel(channel.providerName, folder: channel.groupTitle))
    }

    /// Some panels write a theme where the country goes: "ENF| GULLI" in the folder "FR| ENFANTS".
    /// Gives the name with the folder's country in its place, or as it was when nothing tells the country.
    static func resolvingLabel(_ name: String, folder: String?) -> String {
        guard let folder, let (label, rest) = splitPrefix(name), labels.contains(label),
              let country = splitCountryPrefix(folder).country else { return name }
        return "\(country)|\(rest)"
    }

    /// The name as a viewer would write it: "FR| CANAL+ SPORT FHD ᴿᴬᵂ" is "CANAL+ SPORT".
    static func title(of raw: String) -> String {
        let text = raw.precomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: "full hd", with: "FHD", options: .caseInsensitive)
        let words = withoutPrefix(text).split(whereSeparator: \.isWhitespace)
        let kept = words.enumerated().filter { index, word in
            // As in `init`, the first word is always the station's.
            guard index > 0 else { return true }
            let parts = Self.words(in: String(word))
            return parts.isEmpty || !parts.allSatisfy { qualities[$0] != nil || encodings.contains($0) }
        }
        return kept.map { String($0.element) }.joined(separator: " ")
    }

    /// Drops the mark a panel files its channels under, known ("FR:") or not ("SW|", "4K|").
    private static func withoutPrefix(_ text: String) -> Substring {
        if text.uppercased().hasPrefix("4K|") { return text.dropFirst(3) }
        guard let (code, rest) = splitPrefix(text), !rest.allSatisfy(\.isWhitespace) else { return text[...] }
        let isMark = prefixCountries[code] != nil || labels.contains(code)
            || (code.count <= 4 && text.drop { !$0.isLetter }.dropFirst(code.count).drop { $0 == " " }.first == "|")
        return isMark ? rest : text[...]
    }

    // MARK: Words

    /// Lowercased, accent-free words; "+" is the word "plus".
    private static func words(in text: String) -> [String] {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "+", with: " plus ")
            .replacingOccurrences(of: "&", with: " et ")
            .replacingOccurrences(of: "h.26", with: "h26")
            .replacingOccurrences(of: " fps", with: "fps")
            .replacingOccurrences(of: "full hd", with: "fhd")
            .replacingOccurrences(of: "ultra hd", with: "uhd")
        return folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// "FR: TF1", "|FR| TF1", "[FR] TF1", "FR - TF1". A code counts only when a mark follows it.
    private static func splitCountryPrefix(_ text: String) -> (country: String?, rest: Substring) {
        guard let (code, rest) = splitPrefix(text), let country = prefixCountries[code] else { return (nil, text[...]) }
        return (country, rest)
    }

    /// The lowercased letters before a separating mark, and what follows it.
    private static func splitPrefix(_ text: String) -> (code: String, rest: Substring)? {
        let body = text.drop { !$0.isLetter && !$0.isNumber }
        let code = body.prefix { $0.isLetter }
        let after = body[code.endIndex...].drop { $0 == " " }
        guard !code.isEmpty, let mark = after.first, ":|]-)▎┃".contains(mark) else { return nil }
        return (code.lowercased(), after.dropFirst())
    }

    // MARK: Tables

    private static let qualities: [String: ChannelQuality] = [
        "lq": .sd, "sd": .sd, "480p": .sd, "576p": .sd,
        "hd": .hd, "720p": .hd,
        "fhd": .fullHD, "1080p": .fullHD, "1080i": .fullHD, "1080": .fullHD,
        "uhd": .ultraHD, "4k": .ultraHD, "2160p": .ultraHD, "3840p": .ultraHD, "8k": .ultraHD,
    ]

    private static let encodings: Set<String> = [
        "hevc", "h264", "h265", "x265", "raw", "hdr", "hdr10", "50fps", "60fps", "50hz", "60hz", "backup", "multi",
    ]

    /// Words two feeds spell differently for the same station.
    private static let spellings = ["sports": "sport"]

    /// Stations French guides and playlists call by different names.
    private static let aliases = [
        "lequipe": "lachainelequipe", "lequipetv": "lachainelequipe", "lequipe21": "lachainelequipe",
        "histoiretv": "histoire", "automoto": "automotolachaine",
    ]

    /// Prefixes that name a theme or an offer, not a country.
    private static let labels: Set<String> = ["enf", "kids", "sp", "sport", "sports", "doc", "cine", "prime", "tv", "vip"]

    private static let prefixCountries: [String: String] = [
        "fr": "fr", "fra": "fr", "france": "fr", "be": "be", "bel": "be", "ch": "ch", "ca": "ca", "qc": "ca",
        "uk": "gb", "gb": "gb", "us": "us", "usa": "us", "ie": "ie", "au": "au",
        "de": "de", "ger": "de", "at": "at", "es": "es", "esp": "es", "it": "it", "ita": "it",
        "pt": "pt", "por": "pt", "br": "br", "nl": "nl", "pl": "pl", "tr": "tr", "ro": "ro",
        "gr": "gr", "se": "se", "no": "no", "dk": "dk", "fi": "fi",
        "bg": "bg", "hr": "hr", "rs": "rs", "hu": "hu", "cz": "cz", "sk": "sk", "al": "al", "ru": "ru", "ua": "ua",
        "lt": "lt", "lv": "lv", "lu": "lu", "mt": "mt", "cy": "cy", "ba": "ba", "mx": "mx", "pe": "pe", "uy": "uy",
        "za": "za", "ke": "ke", "ng": "ng", "ae": "ae", "uae": "ae", "ksa": "sa", "il": "il", "in": "in", "jp": "jp",
        "kr": "kr", "hk": "hk", "sg": "sg", "my": "my", "ph": "ph", "vn": "vn", "nz": "nz",
        "arg": "ar", "chl": "cl", "col": "co", "ecu": "ec", "cri": "cr", "pan": "pa", "dom": "do", "slv": "sv", "jam": "jm",
        "idn": "id",
    ]

    /// Codes that end a guide's ids but start a name for another reason: "AR|" is Arabic, "CL|" the Champions League,
    /// "ID" a channel. A name says these countries with three letters.
    private static let guideCountries: Set<String> = ["ar", "cl", "co", "ec", "cr", "pa", "do", "sv", "jm", "id", "sa"]

    /// The mark that files a name under `country`, so that `init` reads it back.
    private static func mark(for country: String) -> String {
        guard prefixCountries[country] != country else { return country }
        return prefixCountries.first { $0.value == country }?.key ?? country
    }

    /// `label` filed under `country` when it names none: "ESPN" is "us|ESPN". `isKnown` tells that the country is the
    /// channel's own and no guess: what stands where the country goes is then a mark, as in "LAT| TYC SPORTS".
    static func filing(_ label: String, under country: String, isKnown: Bool) -> String {
        guard ChannelName(label).country == nil else { return label }
        return "\(mark(for: country))|\(isKnown ? withoutPrefix(label) : label[...])"
    }

    private static let suffixCountries: [String: String] = [
        "fr": "fr", "france": "fr", "uk": "gb", "usa": "us", "us": "us", "de": "de", "es": "es", "it": "it",
        "be": "be", "ch": "ch", "pt": "pt", "nl": "nl",
    ]

    /// The country a folder is about: the one it names, as in "SK| SOUTH KOREA", then the one its mark stands for.
    static func country(ofFolder title: String) -> String? {
        let rest = splitPrefix(title)?.rest ?? title[...]
        let words = words(in: String(rest)).prefix(4)
        for length in stride(from: words.count, to: 0, by: -1) {
            if let named = countryNames[words.prefix(length).joined()] { return named }
        }
        return splitCountryPrefix(title).country
    }

    /// ISO codes by English name, and by the other names playlists use.
    private static let countryNames: [String: String] = {
        let english = Locale(identifier: "en_US")
        var names: [String: String] = [
            "china": "cn", "bosnia": "ba", "macedonia": "mk", "kosovo": "xk", "turkiye": "tr", "turkey": "tr", "hongkong": "hk",
            "kazachstan": "kz", "azerbaycan": "az", "uk": "gb", "usa": "us", "espana": "es", "nederland": "nl",
        ]
        for region in Locale.Region.isoRegions where region.identifier.count == 2 {
            guard let name = english.localizedString(forRegionCode: region.identifier) else { continue }
            names[words(in: name).joined()] = region.identifier.lowercased()
        }
        return names
    }()

    /// The country an XMLTV id ends with: "TF1.fr" is French, "ESPN.us" American. Some guides number theirs: "ESPN.us2".
    static func country(ofGuideId id: String) -> String? {
        guard let dot = id.lastIndex(of: ".") else { return nil }
        let code = id[id.index(after: dot)...].lowercased()
        let letters = String(code.prefix { $0.isLetter })
        guard code.dropFirst(letters.count).allSatisfy(\.isNumber) else { return nil }
        return prefixCountries[letters] ?? (guideCountries.contains(letters) ? letters : nil)
    }

    /// The country a channel is filed under: by its folder, then its name, then its guide id.
    static func country(of channel: UnifiedChannel) -> String? {
        channel.groupTitle.flatMap(country(ofFolder:)) ?? ChannelName(channel.providerName).country
            ?? channel.tvgId.flatMap(country(ofGuideId:))
    }
}
