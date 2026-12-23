// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// What a file or subtitle name says of its release: "Dune.2021.EXTENDED.1080p.BluRay.x264-GROUP".
/// Two releases from the same origin, with the same cut, share their timing.
nonisolated struct ReleaseName: Equatable, Sendable {
    enum Origin: Sendable { case disc, web, tv, dvd, cinema }

    /// The name without punctuation, for telling whether two are the same.
    let words: [String]
    let origin: Origin?
    /// The streaming service a web release came from.
    let service: String?
    let group: String?
    /// What makes the movie longer or shorter: "extended", "unrated".
    let cuts: Set<String>
    let episodes: Set<Episode>

    struct Episode: Hashable, Sendable {
        let season: Int
        let number: Int
    }

    private static let origins: [String: Origin] = {
        let words: [(Origin, [String])] = [
            (.disc, ["bluray", "blu", "bdrip", "brrip", "bdremux", "bd", "uhd", "remux", "hddvd"]),
            (.web, ["web", "webdl", "webrip", "webhd", "amzn", "nf", "dsnp", "hmax", "atvp", "hulu", "pcok", "itunes"]),
            (.tv, ["hdtv", "pdtv", "dsr", "tvrip", "hdtvrip"]),
            (.dvd, ["dvdrip", "dvd", "dvdr", "dvdscr", "dvd5", "dvd9"]),
            (.cinema, ["cam", "hdcam", "telesync", "hdts", "telecine", "hdtc"]),
        ]
        return Dictionary(uniqueKeysWithValues: words.flatMap { origin, words in words.map { ($0, origin) } })
    }()
    private static let services: Set = ["amzn", "nf", "dsnp", "hmax", "atvp", "hulu", "pcok", "itunes"]
    private static let cutWords: Set = ["extended", "unrated", "theatrical", "directors", "imax", "uncut", "remastered", "redux"]
    private static let fileTypes: Set = ["mkv", "mp4", "m4v", "avi", "ts", "m2ts", "mov", "wmv", "webm", "srt", "ass", "ssa", "vtt", "sub", "zip"]

    init(_ name: String) {
        var name = name.replacing("'", with: "")
        let type = (name as NSString).pathExtension.lowercased()
        if Self.fileTypes.contains(type) { name = (name as NSString).deletingPathExtension }

        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        self.words = words
        // A cinema or disc word wins over a plain "web" in the title: the last one said is the release's.
        origin = words.last { Self.origins[$0] != nil }.flatMap { Self.origins[$0] }
        service = words.first(where: Self.services.contains)
        cuts = Set(words.filter(Self.cutWords.contains))
        episodes = Self.episodes(in: name)
        group = Self.group(in: name, words: words)
    }

    /// The word after the last hyphen, or the whole name when it is a single word ("DIMENSION").
    private static func group(in name: String, words: [String]) -> String? {
        let candidate: String
        if words.count == 1 {
            candidate = words[0]
        } else if let hyphen = name.lastIndex(of: "-") {
            candidate = name[name.index(after: hyphen)...].lowercased().prefix { $0.isLetter || $0.isNumber }.description
        } else {
            return nil
        }
        guard candidate.count > 1, origins[candidate] == nil, !["dl", "ray", "rip"].contains(candidate), !candidate.allSatisfy(\.isNumber),
              candidate.wholeMatch(of: /s\d+e\d+|\d+p/) == nil else { return nil }
        return candidate
    }

    /// "S01E02", "S01E02E03" and "1x02".
    static func episodes(in name: String) -> Set<Episode> {
        var found = Set<Episode>()
        for match in name.matches(of: /(?i)s(\d{1,2})[ ._]?((?:e\d{1,3}[-._ ]?)+)/) {
            guard let season = Int(match.1) else { continue }
            for number in match.2.matches(of: /\d+/) { found.insert(Episode(season: season, number: Int(number.0) ?? 0)) }
        }
        if found.isEmpty, let match = name.firstMatch(of: /(?:^|[^0-9A-Za-z])(\d{1,2})x(\d{2,3})(?![0-9])/),
           let season = Int(match.1), let number = Int(match.2) {
            found.insert(Episode(season: season, number: number))
        }
        return found
    }
}
