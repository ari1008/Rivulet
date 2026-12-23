// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// A subtitle the player can open, read from what a source sent or a file the person picked.
nonisolated struct SubtitleFile: Equatable, Sendable {
    /// The engine reads all of these from a local file. VobSub is a pair: the index and its pictures.
    enum Format: String, Codable, Sendable { case srt, ass, vtt, sup, idx }

    let name: String
    let format: Format
    let data: Data
    /// The `.sub` that goes with an `.idx`.
    var pictures: Data?

    /// A picked file larger than this is no subtitle. Image subtitles of a long movie reach 100 MB.
    static let maxBytes = 200 * 1024 * 1024

    /// What the file picker offers.
    static let fileExtensions = ["srt", "ass", "ssa", "vtt", "sup", "idx", "sub", "zip", "txt"]

    /// `files` is one download, or what the person picked at once: a subtitle, a zip, or an `.idx` with its `.sub`.
    static func read(_ files: [(name: String, data: Data)], for query: SubtitleQuery?) throws -> SubtitleFile {
        let opened = files.flatMap { file in ZipArchive.isZip(file.data) ? unzipped(file.data) : [file] }
        // A pair's `.sub` is only pictures: it is not a subtitle by itself.
        let readable = opened.compactMap { file -> SubtitleFile? in
            guard let (format, data) = recognize(file.data) else { return nil }
            guard format == .idx else { return SubtitleFile(name: file.name, format: format, data: data) }
            let base = (file.name as NSString).deletingPathExtension.lowercased()
            let subs = opened.filter { ($0.name as NSString).pathExtension.lowercased() == "sub" }
            guard let pictures = subs.first(where: { ($0.name as NSString).deletingPathExtension.lowercased() == base }) ?? (subs.count == 1 ? subs[0] : nil)
            else { return nil }
            return SubtitleFile(name: file.name, format: .idx, data: data, pictures: pictures.data)
        }
        guard let best = best(of: readable, for: query) else { throw SubtitleSourceError.unreadable }
        return best
    }

    /// A pack holds a whole season, or one subtitle in several versions.
    private static func best(of files: [SubtitleFile], for query: SubtitleQuery?) -> SubtitleFile? {
        guard let query else { return files.first }
        var files = files.map { (file: $0, release: ReleaseName($0.name)) }
        if let episode = query.title.episode, files.contains(where: { !$0.release.episodes.isEmpty }) {
            files = files.filter { $0.release.episodes.contains(.init(season: episode.season, number: episode.number)) }
        }
        let playing = query.fileName.map(ReleaseName.init)
        // `max` keeps the last of equals, and the first is the one a pack puts forward.
        return files.reversed().max { SubtitleRanking.fit($0.release, playing).score < SubtitleRanking.fit($1.release, playing).score }?.file
    }

    private static func unzipped(_ data: Data) -> [(name: String, data: Data)] {
        guard let archive = try? ZipArchive(data) else { return [] }
        return archive.entries
            .filter { fileExtensions.contains(($0.name as NSString).pathExtension.lowercased()) }
            .prefix(200)
            .compactMap { entry in (try? archive.data(of: entry)).map { (entry.name, $0) } }
    }

    // MARK: - Recognizing

    /// By content, not by name: a source can answer with a web page, and a `.txt` can be a subtitle.
    private static func recognize(_ data: Data) -> (Format, Data)? {
        if data.starts(with: [0x50, 0x47]) { return (.sup, data) }
        guard let text = text(of: data) else { return nil }
        let start = text.prefix(4000).trimmingCharacters(in: .whitespacesAndNewlines.union(["\u{FEFF}"]))
        let format: Format
        if start.hasPrefix("WEBVTT") { format = .vtt }
        else if start.contains("[Script Info]") || text.contains("[Events]") { format = .ass }
        else if start.contains("VobSub index file") { format = .idx }
        else if text.firstMatch(of: /\d{1,2}:\d{2}:\d{2}[,.]\d{1,3}\s*-->\s*\d{1,2}:\d{2}:\d{2}/) != nil { format = .srt }
        else { return nil }
        // The engine reads UTF-8 and the old one-byte encodings, not UTF-16.
        return (format, isUTF16(data) ? Data(text.utf8) : data)
    }

    /// The text in whatever encoding it is; accents can be wrong in an old one, which does not matter for recognizing it.
    static func text(of data: Data) -> String? {
        if isUTF16(data) { return String(data: data, encoding: .utf16) }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
    }

    private static func isUTF16(_ data: Data) -> Bool { data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) }

    /// The words alone, without numbers, times and tags, to tell the language from.
    var spokenText: String? {
        guard format != .sup, format != .idx, let text = Self.text(of: data) else { return nil }
        let lines = text.split(whereSeparator: \.isNewline).lazy
            .map { $0.hasPrefix("Dialogue:") ? $0.split(separator: ",", maxSplits: 9).last ?? "" : $0 }
            .filter { line in !line.contains("-->") && line.contains(where: \.isLetter) }
        return lines.prefix(400).joined(separator: "\n").replacing(/<[^>]*>|\{[^}]*\}/, with: "")
    }
}
