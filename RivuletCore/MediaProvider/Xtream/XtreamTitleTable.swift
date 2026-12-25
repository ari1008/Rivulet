// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The films, or the series, of a subscription as they sit on disk. A panel lists 200,000 of them: read as Swift
/// values they took seconds and hundreds of megabytes. Here the text stays in the file, mapped, and a title is made
/// when it is shown; memory holds only the numbers that lists are sorted, filtered and searched by.
///
/// A title is known by its place, from 0, in the panel's order.
nonisolated struct XtreamTitleTable: Sendable {
    /// What precedes the text in the file.
    private struct Index: Codable {
        var version = XtreamTitleTable.version
        var readAt: Date
        var categories: [XtreamCategory]
        /// The places in each of `categories`.
        var members: [Data]
        /// Where each title's text ends.
        var ends: Data
        /// Where each title's search name ends.
        var nameEnds: Data
        /// How much of a search name is the "fr " that panels put in front.
        var tags: Data
        var ids: Data
        var added: Data
        var years: Data
        var ratings: Data
        var adults: Data
        var byName: Data
        var textLength: Int
    }

    private static let version = 1
    private static let field: Character = "\u{1F}"

    let readAt: Date
    let categories: [XtreamCategory]
    let members: [[UInt32]]
    let added: [Int]
    /// 0 for none.
    let years: [Int16]
    /// -1 for none.
    let ratings: [Float]
    /// Marked for adults by the panel.
    let adults: [UInt32]
    /// Every place, in the order of the names.
    let byName: [UInt32]
    private let ids: [UInt64]
    private let ends: [UInt32]
    private let nameEnds: [UInt32]
    private let tags: [UInt8]
    private let text: Data
    private let names: Data

    var count: Int { ids.count }

    // MARK: Making

    /// Sorts the names and writes the file: seconds of work for a big panel, for a background task.
    static func write(_ shelf: XtreamShelf, readAt: Date, to file: URL) throws {
        let titles = shelf.titles
        var text = Data(), names = Data(), ends: [UInt32] = [], nameEnds: [UInt32] = [], tags: [UInt8] = []
        for title in titles {
            text.append(contentsOf: written(title).utf8)
            ends.append(UInt32(text.count))
            let name = SearchRank.normalized(title.name).utf8, bare = SearchRank.normalized(title.sortName).utf8
            names.append(contentsOf: name)
            nameEnds.append(UInt32(names.count))
            tags.append(UInt8(clamping: name.count - bare.count))
        }
        let places = Dictionary(shelf.categories.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        var members = [[UInt32]](repeating: [], count: shelf.categories.count)
        for (place, title) in titles.enumerated() {
            for category in title.categories.compactMap({ places[$0] }) { members[category].append(UInt32(place)) }
        }
        let keys = titles.map { sortKey($0.sortName) }
        let byName = titles.indices.sorted { (keys[$0], $0) < (keys[$1], $1) }
        let index = Index(
            readAt: readAt, categories: shelf.categories, members: members.map(packed), ends: packed(ends), nameEnds: packed(nameEnds),
            tags: packed(tags), ids: packed(titles.map { hash($0.id) }), added: packed(titles.map(\.added)),
            years: packed(titles.map { Int16(clamping: $0.year ?? 0) }), ratings: packed(titles.map { Float($0.rating ?? -1) }),
            adults: packed(titles.indices.filter { titles[$0].isAdult }.map(UInt32.init)), byName: packed(byName.map(UInt32.init)),
            textLength: text.count)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let head = try encoder.encode(index)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (packed([UInt64(head.count)]) + head + text + names).write(to: file, options: .atomic)
    }

    /// nil when there is no file, or not one of this version.
    init?(file: URL) {
        guard let data = try? Data(contentsOf: file, options: .alwaysMapped), data.count > 8,
              let length = Self.unpacked(data.prefix(8), as: UInt64.self).first, length < data.count - 8,
              let index = try? PropertyListDecoder().decode(Index.self, from: data.dropFirst(8).prefix(Int(length))),
              index.version == Self.version else { return nil }
        let body = data.dropFirst(8 + Int(length))
        readAt = index.readAt
        categories = index.categories
        members = index.members.map { Self.unpacked($0) }
        ends = Self.unpacked(index.ends)
        nameEnds = Self.unpacked(index.nameEnds)
        tags = Self.unpacked(index.tags)
        ids = Self.unpacked(index.ids)
        added = Self.unpacked(index.added)
        years = Self.unpacked(index.years)
        ratings = Self.unpacked(index.ratings)
        adults = Self.unpacked(index.adults)
        byName = Self.unpacked(index.byName)
        text = body.prefix(index.textLength)
        names = body.dropFirst(index.textLength)
        // A file cut short is no file.
        guard text.count == Int(ends.last ?? 0), names.count == Int(nameEnds.last ?? 0) else { return nil }
    }

    // MARK: Reading

    func title(_ place: Int) -> XtreamTitle {
        let fields = String(decoding: Self.piece(place, of: text, ends: ends), as: UTF8.self)
            .split(separator: Self.field, omittingEmptySubsequences: false).map(String.init)
        func field(_ index: Int) -> String? { fields[index].isEmpty ? nil : fields[index] }
        return XtreamTitle(
            id: fields[0], name: fields[1], sortName: fields[2], year: Int(fields[3]), poster: field(4), backdrop: field(5),
            rating: Double(fields[6]), added: added[place], categories: fields[7].split(separator: ",").map(String.init),
            container: field(8), tmdb: field(9), isAdult: fields[10] == "1")
    }

    func place(ofID id: String) -> Int? {
        let hash = Self.hash(id)
        return ids.indices.first { ids[$0] == hash && title($0).id == id }
    }

    /// The places of several ids at once.
    func places(ofIDs wanted: Set<String>) -> Set<Int> {
        let hashes = Set(wanted.map(Self.hash))
        return Set(ids.indices.filter { hashes.contains(ids[$0]) })
    }

    /// Titles the panel says nothing about (no year, no rating) come last whichever way it goes.
    func sorted(_ places: [Int], by sort: SortOption) -> [Int] {
        func by<Key: Comparable>(_ key: (Int) -> Key, ascending: Bool, isKnown: (Int) -> Bool = { _ in true }) -> [Int] {
            places.sorted { a, b in
                guard isKnown(a), isKnown(b) else { return isKnown(a) || !isKnown(b) && a < b }
                let left = key(a), right = key(b)
                return left == right ? a < b : ascending ? left < right : left > right
            }
        }
        func byNames() -> [Int] {
            var isWanted = [Bool](repeating: false, count: count)
            for place in places { isWanted[place] = true }
            return byName.map(Int.init).filter { isWanted[$0] }
        }
        return switch sort {
        case .titleAsc: byNames()
        case .titleDesc: byNames().reversed()
        case .releaseDateDesc: by({ years[$0] }, ascending: false, isKnown: { years[$0] > 0 })
        case .releaseDateAsc: by({ years[$0] }, ascending: true, isKnown: { years[$0] > 0 })
        case .ratingDesc: by({ ratings[$0] }, ascending: false, isKnown: { ratings[$0] >= 0 })
        case .addedAtAsc: by({ added[$0] }, ascending: true)
        case .addedAtDesc, .lastContentAddedDesc: by({ added[$0] }, ascending: false)
        }
    }

    /// The titles whose name has every word of `query` (normalized), best match first.
    func search(_ query: String, limit: Int, where isShown: (Int) -> Bool) -> [Int] {
        let words = query.split(separator: " ").map { Data($0.utf8) }
        var ranked: [SearchRank: [Int]] = [:]
        names.withUnsafeBytes { bytes in
            var start = 0
            for place in nameEnds.indices {
                let name = UnsafeRawBufferPointer(rebasing: bytes[start..<Int(nameEnds[place])])
                start = Int(nameEnds[place])
                guard words.allSatisfy({ Self.contains($0, in: name) }), isShown(place) else { continue }
                let bare = String(decoding: name.dropFirst(Int(tags[place])), as: UTF8.self)
                ranked[SearchRank.of(normalized: bare, query: query), default: []].append(place)
            }
        }
        return Array(ranked.sorted { $0.key > $1.key }.flatMap(\.value).prefix(limit))
    }

    // MARK: Bytes

    private static func contains(_ word: Data, in name: UnsafeRawBufferPointer) -> Bool {
        word.withUnsafeBytes { memmem(name.baseAddress, name.count, $0.baseAddress, $0.count) != nil }
    }

    private static func piece(_ place: Int, of data: Data, ends: [UInt32]) -> Data {
        let start = place == 0 ? 0 : Int(ends[place - 1])
        return data[(data.startIndex + start)..<(data.startIndex + Int(ends[place]))]
    }

    private static func written(_ title: XtreamTitle) -> String {
        let year = title.year.map { String($0) } ?? "", rating = title.rating.map { String($0) } ?? ""
        let fields: [String] = [
            title.id, title.name, title.sortName, year, title.poster ?? "", title.backdrop ?? "", rating,
            title.categories.joined(separator: ","), title.container ?? "", title.tmdb ?? "", title.isAdult ? "1" : "",
        ]
        return fields.map { $0.utf8.contains(0x1F) ? $0.replacingOccurrences(of: String(field), with: " ") : $0 }.joined(separator: String(field))
    }

    /// Compares as text does without its case and accents, "Rocky 2" before "Rocky 10". Comparing the names themselves
    /// took ten times longer.
    private static func sortKey(_ name: String) -> String {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        guard folded.utf8.contains(where: { (0x30...0x39).contains($0) }) else { return folded }
        return folded.replacing(/[0-9]+/) { String(repeating: "0", count: max(0, 12 - $0.output.count)) + $0.output }
    }

    /// FNV-1a: the same at every launch, unlike `Hasher`.
    private static func hash(_ id: String) -> UInt64 {
        id.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }

    private static func packed<Number: BitwiseCopyable>(_ numbers: [Number]) -> Data { numbers.withUnsafeBytes { Data($0) } }

    private static func unpacked<Number: BitwiseCopyable>(_ data: Data, as type: Number.Type = Number.self) -> [Number] {
        [Number](unsafeUninitializedCapacity: data.count / MemoryLayout<Number>.stride) { buffer, count in
            count = data.copyBytes(to: buffer) / MemoryLayout<Number>.stride
        }
    }
}
