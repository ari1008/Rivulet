// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

//  The films and series of an XC panel. As for the channels, replies are walked by hand: panels mix
//  numbers and strings, write one picture as a string or a list, and an empty reply as `[]`.

import Foundation

extension XtreamService {
    // MARK: Requests

    /// Every film, or every series, with the categories that hold them. A category list that fails
    /// only costs the categories.
    func shelf(_ kind: XtreamShelf.Kind) async throws -> XtreamShelf {
        let titles = try await titles(kind)
        let categories = try? await json(action(kind == .films ? "get_vod_categories" : "get_series_categories"))
        return Self.shelf(titles: titles, categories: categories)
    }

    private func titles(_ kind: XtreamShelf.Kind) async throws -> [XtreamTitle] {
        let (data, status) = try await reply(action(kind == .films ? "get_vod_streams" : "get_series"))
        if status == 200, let titles = JSONPieces.map(data, { Self.title(kind, from: $0) }) { return titles }
        // Anything but a list: the error it stands for, or an empty shelf.
        return Self.titles(kind, from: try Self.parse(data, status: status))
    }

    func film(id: String) async throws -> XtreamFilm {
        Self.film(from: try await json(action("get_vod_info", URLQueryItem(name: "vod_id", value: id))))
    }

    func series(id: String) async throws -> XtreamSeries {
        Self.series(from: try await json(action("get_series_info", URLQueryItem(name: "series_id", value: id))))
    }

    private nonisolated func action(_ name: String, _ query: URLQueryItem...) -> URL {
        endpoint("player_api.php", query: [URLQueryItem(name: "action", value: name)] + query)
    }

    /// `/movie/<user>/<pass>/<id>.<ext>`, or `/series/…` for an episode. Holds the password: never logged.
    nonisolated func fileURL(_ kind: XtreamShelf.Kind, id: String, container: String?) -> URL {
        account.server
            .appending(component: kind == .films ? "movie" : "series")
            .appending(component: account.username)
            .appending(component: account.password)
            .appending(component: "\(id).\(container ?? "mp4")")
    }

    // MARK: Lists

    nonisolated static func shelf(_ kind: XtreamShelf.Kind, titles: Any, categories: Any?) -> XtreamShelf {
        shelf(titles: self.titles(kind, from: titles), categories: categories)
    }

    private nonisolated static func titles(_ kind: XtreamShelf.Kind, from list: Any) -> [XtreamTitle] {
        (list as? [[String: Any]] ?? []).compactMap { title(kind, from: $0) }
    }

    private nonisolated static func shelf(titles: [XtreamTitle], categories: Any?) -> XtreamShelf {
        var seen = Set<String>()
        return XtreamShelf(
            titles: titles.filter { seen.insert($0.id).inserted },
            categories: (categories as? [[String: Any]] ?? []).compactMap { category in
                guard let id = string(category["category_id"]), let name = string(category["category_name"]) else { return nil }
                return XtreamCategory(id: id, name: name)
            })
    }

    private nonisolated static func title(_ kind: XtreamShelf.Kind, from raw: [String: Any]) -> XtreamTitle? {
        guard let id = string(raw[kind == .films ? "stream_id" : "series_id"]),
              let written = string(raw["name"]) ?? string(raw["title"]), !isSectionHeader(written) else { return nil }
        let name = splitYear(written)
        let listed = ([raw["category_id"] as Any] + (raw["category_ids"] as? [Any] ?? [])).compactMap(string)
        return XtreamTitle(
            id: id, name: name.title, sortName: withoutTag(name.title),
            year: year(string(raw["year"])) ?? year(releaseDate(raw)) ?? name.year,
            poster: picture(raw[kind == .films ? "stream_icon" : "cover"]),
            backdrop: picture(raw["backdrop_path"]),
            rating: rating(raw["rating"]),
            added: int(raw[kind == .films ? "added" : "last_modified"]) ?? 0,
            categories: listed.reduce(into: []) { if !$0.contains($1) { $0.append($1) } },
            container: string(raw["container_extension"]),
            tmdb: tmdb(raw),
            isAdult: int(raw["is_adult"]) == 1)
    }

    // MARK: Details

    nonisolated static func film(from json: Any) -> XtreamFilm {
        let root = json as? [String: Any] ?? [:]
        let info = root["info"] as? [String: Any] ?? [:]
        let data = root["movie_data"] as? [String: Any] ?? [:]
        return XtreamFilm(about: about(info), file: file(info, container: data["container_extension"]))
    }

    nonisolated static func series(from json: Any) -> XtreamSeries {
        let root = json as? [String: Any] ?? [:]
        let episodes = episodes(root["episodes"])
        let described = Dictionary((root["seasons"] as? [[String: Any]] ?? []).compactMap { raw -> (Int, [String: Any])? in
            int(raw["season_number"]).map { ($0, raw) }
        }, uniquingKeysWith: { first, _ in first })
        // Only seasons with something to play: panels describe the ones they lack too.
        let seasons = Set(episodes.map(\.season)).sorted().map { number in
            let raw = described[number] ?? [:]
            return XtreamSeries.Season(number: number, name: string(raw["name"]),
                                       poster: picture(raw["cover_big"]) ?? picture(raw["cover"]), overview: string(raw["overview"]))
        }
        return XtreamSeries(about: about(root["info"] as? [String: Any] ?? [:]), seasons: seasons, episodes: episodes)
    }

    /// Panels send a list of episodes under each season's number, or a list of those lists.
    private nonisolated static func episodes(_ json: Any?) -> [XtreamSeries.Episode] {
        let groups: [(season: Int?, list: Any)] = switch json {
        case let seasons as [String: Any]: seasons.map { (Int($0.key), $0.value) }
        case let lists as [Any]: lists.map { (nil, $0) }
        default: []
        }
        var seen = Set<String>()
        return groups.flatMap { group in
            (group.list as? [[String: Any]] ?? []).enumerated().compactMap { index, raw -> XtreamSeries.Episode? in
                guard let id = string(raw["id"]), seen.insert(id).inserted else { return nil }
                let info = raw["info"] as? [String: Any] ?? [:]
                return XtreamSeries.Episode(
                    id: id, season: int(raw["season"]) ?? group.season ?? 1, number: int(raw["episode_num"]) ?? index + 1,
                    title: string(raw["title"]), overview: string(info["plot"]) ?? string(info["overview"]),
                    still: picture(info["movie_image"]) ?? picture(info["cover_big"]), releaseDate: releaseDate(info),
                    file: file(info, container: raw["container_extension"]))
            }
        }
        .sorted { ($0.season, $0.number) < ($1.season, $1.number) }
    }

    private nonisolated static func about(_ info: [String: Any]) -> XtreamAbout {
        XtreamAbout(
            overview: string(info["plot"]) ?? string(info["description"]),
            poster: picture(info["cover_big"]) ?? picture(info["movie_image"]) ?? picture(info["cover"]),
            backdrop: picture(info["backdrop_path"]),
            releaseDate: releaseDate(info),
            contentRating: string(info["mpaa_rating"]) ?? string(info["age"]),
            rating: rating(info["rating"]),
            genres: names(info["genre"], separators: ",/"),
            cast: names(info["cast"] ?? info["actors"], separators: ","),
            directors: names(info["director"], separators: ","),
            country: string(info["country"]),
            trailer: string(info["youtube_trailer"]),
            tmdb: tmdb(info))
    }

    private nonisolated static func file(_ info: [String: Any], container: Any?) -> XtreamFile {
        let video = info["video"] as? [String: Any] ?? [:]
        return XtreamFile(container: string(container), duration: duration(info),
                          // Panels give it in kilobits.
                          bitrate: int(info["bitrate"]).flatMap { $0 > 0 ? $0 * 1000 : nil },
                          videoCodec: string(video["codec_name"]), width: int(video["width"]), height: int(video["height"]))
    }

    // MARK: Fields

    /// "Dune (2021)" as a name and a year.
    nonisolated static func splitYear(_ name: String) -> (title: String, year: Int?) {
        guard name.hasSuffix(")"), let open = name.lastIndex(of: "("),
              let found = year(String(name[name.index(after: open)...].dropLast())),
              name.distance(from: open, to: name.endIndex) == 6 else { return (name, nil) }
        let title = name[..<open].trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? (name, nil) : (title, found)
    }

    /// "FR - Dune" and "|FR| Dune" are "Dune": what a panel puts in front is short and in capitals.
    nonisolated static func withoutTag(_ name: String) -> String {
        let start = name.prefix(12)
        let end = start.lastIndex(of: "|").map { name.index(after: $0) } ?? start.range(of: " - ")?.upperBound
        guard let end else { return name }
        let tag = name[..<end], rest = name[end...].trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty, tag.contains(where: \.isUppercase), !tag.contains(where: \.isLowercase) else { return name }
        return rest
    }

    private nonisolated static func year(_ text: String?) -> Int? {
        text.flatMap { Int($0.prefix(4)) }.flatMap { (1880...2100).contains($0) ? $0 : nil }
    }

    /// Each panel's spelling of the same field; only a real "2021-09-15" is kept whole.
    private nonisolated static func releaseDate(_ raw: [String: Any]) -> String? {
        ["releasedate", "releaseDate", "release_date", "air_date"].lazy.compactMap { string(raw[$0]) }.first { year($0) != nil }
    }

    private nonisolated static func rating(_ value: Any?) -> Double? {
        double(value).flatMap { $0 > 0 && $0 <= 10 ? $0 : nil }
    }

    private nonisolated static func tmdb(_ raw: [String: Any]) -> String? {
        (int(raw["tmdb_id"]) ?? int(raw["tmdb"])).flatMap { $0 > 0 ? String($0) : nil }
    }

    /// The address of a picture, or the first of a list of them.
    private nonisolated static func picture(_ value: Any?) -> String? {
        let first = (value as? [Any])?.lazy.compactMap(string).first ?? string(value)
        return first.flatMap { $0.lowercased().hasPrefix("http") ? $0 : nil }
    }

    private nonisolated static func names(_ value: Any?, separators: String) -> [String] {
        var seen = Set<String>()
        return (string(value) ?? "").split { separators.contains($0) }
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Seconds, or a clock's "01:52:10".
    private nonisolated static func duration(_ info: [String: Any]) -> TimeInterval? {
        if let seconds = double(info["duration_secs"]), seconds > 0 { return seconds }
        let clock = (string(info["duration"]) ?? "").split(separator: ":").map { Double($0) }
        guard clock.count == 3, let h = clock[0], let m = clock[1], let s = clock[2] else { return nil }
        let seconds = h * 3600 + m * 60 + s
        return seconds > 0 ? seconds : nil
    }
}
