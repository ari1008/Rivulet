// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The file letterboxd.com/import reads. Letterboxd gives personal apps no API, so this is how movies get there.
nonisolated enum LetterboxdExport {
    static func csv(_ movies: [WatchedMovie], score: (TrackedTitle) -> Int?, calendar: Calendar = .current) -> String {
        var seen = Set<String>()
        let rows = movies.sorted { $0.date < $1.date }.map { movie in
            let title = movie.title
            let day = calendar.dateComponents([.year, .month, .day], from: movie.date)
            let date = String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
            let rating = score(title).map { String(format: "%g", locale: Locale(identifier: "en_US_POSIX"), Double($0) / 2) }
            return [title.ids.tmdb.map(String.init), title.ids.imdb, title.title, title.year.map(String.init), date, rating,
                    seen.insert(title.key).inserted ? "false" : "true"].map { quoted($0 ?? "") }.joined(separator: ",")
        }
        return (["tmdbID,imdbID,Title,Year,WatchedDate,Rating,Rewatch"] + rows).joined(separator: "\n") + "\n"
    }

    private static func quoted(_ field: String) -> String {
        guard field.contains(where: { ",\"\n\r".contains($0) }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
