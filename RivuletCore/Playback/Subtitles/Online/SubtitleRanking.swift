// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// A subtitle in the one list shown, with the copies of it other sources offer.
nonisolated struct RankedSubtitle: Identifiable, Equatable, Sendable {
    /// Why it should be in sync, best first.
    enum Match: Int, Comparable, Sendable {
        case exact, sameRelease, sameOrigin, unknown, differentRelease

        static func < (lhs: Match, rhs: Match) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    let subtitle: OnlineSubtitle
    /// The release name closest to the playing file.
    let release: String?
    let match: Match
    let score: Int
    /// Every source that has it, `subtitle`'s included, in the order they are tried.
    var copies: [OnlineSubtitle]

    var id: String { subtitle.id }
    var sources: [SubtitleSourceKind] { copies.map(\.source).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
}

/// Turns what every source found into one list: the preferred language first, then the likeliest to be in sync.
nonisolated enum SubtitleRanking {
    static func rank(_ found: [OnlineSubtitle], for query: SubtitleQuery) -> [RankedSubtitle] {
        let file = query.fileName.map(ReleaseName.init)
        // A source can list the same subtitle twice.
        var seen: Set<OnlineSubtitle.ID> = []
        let ranked = found.filter { seen.insert($0.id).inserted }.compactMap { rate($0, against: file, query) }.sorted { isBetter($0, $1, query) }
        return withoutDuplicates(ranked)
    }

    /// The one to turn on without asking: in the preferred language, with the whole dialogue, and not in `tried`.
    static func best(of list: [RankedSubtitle], language: String, except tried: Set<String> = []) -> RankedSubtitle? {
        list.first { $0.subtitle.language == language && !$0.subtitle.isForced && !tried.contains($0.id) }
    }

    // MARK: - Rating

    private static func rate(_ subtitle: OnlineSubtitle, against file: ReleaseName?, _ query: SubtitleQuery) -> RankedSubtitle? {
        let releases = subtitle.releases.map { (name: $0, parsed: ReleaseName($0)) }
        let usable = releases.filter { concernsEpisode($0.parsed, query) }
        // Every name it goes by is another episode's.
        if usable.isEmpty, !releases.isEmpty, !subtitle.matchesHash { return nil }

        let closest = usable.map { (name: $0.name, fit: fit($0.parsed, file)) }.max { $0.fit.score < $1.fit.score }
        var score = closest?.fit.score ?? 0
        var match = closest?.fit.match ?? .unknown
        if subtitle.matchesHash {
            score += 1000
            match = .exact
        }
        if let wanted = query.framesPerSecond, let made = subtitle.framesPerSecond, !subtitle.matchesHash, abs(wanted - made) > 0.1 {
            // Made for another speed, it drifts further away minute after minute.
            score -= 150
            match = max(match, .differentRelease)
        }
        if subtitle.isTrusted { score += 15 }
        if subtitle.isMachineMade { score -= 120 }
        if subtitle.isHearingImpaired != query.prefersHearingImpaired { score -= 20 }
        // Popularity only settles what the names leave open.
        score += min(40, Int(log10(Double(1 + max(0, subtitle.downloads))) * 8))
        return RankedSubtitle(subtitle: subtitle, release: closest?.name, match: match, score: score, copies: [subtitle])
    }

    private static func concernsEpisode(_ release: ReleaseName, _ query: SubtitleQuery) -> Bool {
        guard let episode = query.title.episode, !release.episodes.isEmpty else { return true }
        return release.episodes.contains(.init(season: episode.season, number: episode.number))
    }

    /// How close a subtitle's release is to the playing file's.
    static func fit(_ release: ReleaseName, _ file: ReleaseName?) -> (score: Int, match: RankedSubtitle.Match) {
        guard let file, !file.words.isEmpty else { return (0, .unknown) }
        if release.words == file.words { return (500, .sameRelease) }
        var score = 0
        var match = RankedSubtitle.Match.unknown
        if let theirs = release.origin, let ours = file.origin {
            score += theirs == ours ? 100 : theirs == .cinema || ours == .cinema ? -200 : -80
            match = theirs == ours ? .sameOrigin : .differentRelease
        }
        if let service = release.service, service == file.service { score += 40 }
        if let group = release.group, group == file.group, match != .differentRelease {
            score += 200
            match = .sameRelease
        }
        // A longer or shorter cut runs out of sync at the first added scene, whoever made it.
        if release.origin != nil, release.cuts != file.cuts { return (-200, .differentRelease) }
        return (score, match)
    }

    // MARK: - Order and duplicates

    private static func isBetter(_ a: RankedSubtitle, _ b: RankedSubtitle, _ query: SubtitleQuery) -> Bool {
        func place(_ item: RankedSubtitle) -> Int { query.languages.firstIndex(of: item.subtitle.language) ?? query.languages.count }
        if place(a) != place(b) { return place(a) < place(b) }
        if a.subtitle.isForced != b.subtitle.isForced { return b.subtitle.isForced }
        if a.score != b.score { return a.score > b.score }
        return a.id < b.id
    }

    /// The same release in the same language from several sources is one row. `list` is sorted, so the best copy names it.
    private static func withoutDuplicates(_ list: [RankedSubtitle]) -> [RankedSubtitle] {
        var places: [String: Int] = [:]
        var unique: [RankedSubtitle] = []
        for item in list {
            let words = item.release.map { ReleaseName($0).words } ?? []
            // A short name ("BluRay") says too little for two subtitles to be the same one.
            let key = words.count < 4 ? item.id
                : [item.subtitle.language, "\(item.subtitle.isHearingImpaired)", "\(item.subtitle.isForced)", words.joined(separator: ".")].joined(separator: "|")
            // Two of one source are two subtitles, whatever their name.
            if let place = places[key], !unique[place].copies.contains(where: { $0.source == item.subtitle.source }) {
                unique[place].copies.append(item.subtitle)
            } else if places[key] == nil {
                places[key] = unique.count
                unique.append(item)
            } else {
                unique.append(item)
            }
        }
        let order = SubtitleSourceKind.allCases
        for index in unique.indices {
            unique[index].copies.sort { order.firstIndex(of: $0.source)! < order.firstIndex(of: $1.source)! }
        }
        return unique
    }
}
