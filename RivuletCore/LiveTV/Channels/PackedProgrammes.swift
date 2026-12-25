// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// A station's programmes, compressed a day or so at a time. A big provider's guide holds hundreds of thousands,
/// which took hundreds of megabytes as they are, while a page shows a few hours of them.
nonisolated struct PackedProgrammes: Codable, Sendable {
    private struct Block: Codable {
        let from: Date
        let to: Date
        let packed: Data
    }

    static let programmesPerBlock = 24
    /// XML text cannot hold these characters.
    private static let field: UInt8 = 0x1F, record: UInt8 = 0x1E

    private let channelId: String
    private var blocks: [Block] = []

    var isEmpty: Bool { blocks.isEmpty }

    init(_ programmes: [XMLTVParser.ParsedProgram] = [], channelId: String) {
        self.channelId = channelId
        append(programmes)
    }

    mutating func append(_ programmes: [XMLTVParser.ParsedProgram]) {
        blocks += stride(from: 0, to: programmes.count, by: Self.programmesPerBlock).compactMap { start in
            let part = programmes[start..<min(start + Self.programmesPerBlock, programmes.count)]
            guard let from = part.map(\.start).min(), let to = part.map(\.stop).max() else { return nil }
            let text = Data(part.map(Self.written).joined(separator: "\u{1E}").utf8)
            guard let packed = try? (text as NSData).compressed(using: .lz4) else { return nil }
            return Block(from: from, to: to, packed: packed as Data)
        }
    }

    /// What airs between two times.
    func programmes(from start: Date, to end: Date) -> [XMLTVParser.ParsedProgram] {
        blocks.filter { $0.to > start && $0.from < end }.flatMap { block -> [XMLTVParser.ParsedProgram] in
            guard let text = try? (block.packed as NSData).decompressed(using: .lz4) as Data else { return [] }
            return [UInt8](text).split(separator: Self.record).compactMap(read)
        }
        .filter { $0.stop > start && $0.start < end }
    }

    private static func written(_ programme: XMLTVParser.ParsedProgram) -> String {
        // The three pictures are often the same one.
        func picture(_ url: String?) -> String { url == programme.icon ? "=" : url ?? "" }
        let fields: [String] = [
            String(programme.start.timeIntervalSince1970), String(programme.stop.timeIntervalSince1970),
            programme.title, programme.subtitle ?? "", programme.description ?? "", programme.category ?? "",
            programme.icon ?? "", picture(programme.posterIcon), picture(programme.landscapeIcon),
            programme.episodeNum ?? "", programme.isNew ? "1" : "", programme.year.map(String.init) ?? "",
        ]
        return fields.joined(separator: "\u{1F}")
    }

    private func read(_ record: ArraySlice<UInt8>) -> XMLTVParser.ParsedProgram? {
        let fields = record.split(separator: Self.field, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        guard fields.count == 12, let start = Double(fields[0]), let stop = Double(fields[1]) else { return nil }
        func text(_ index: Int) -> String? { fields[index].isEmpty ? nil : fields[index] }
        func picture(_ index: Int) -> String? { fields[index] == "=" ? text(6) : text(index) }
        return XMLTVParser.ParsedProgram(
            channelId: channelId, start: Date(timeIntervalSince1970: start), stop: Date(timeIntervalSince1970: stop),
            title: fields[2], subtitle: text(3), description: text(4), category: text(5),
            icon: text(6), posterIcon: picture(7), landscapeIcon: picture(8),
            episodeNum: text(9), isNew: !fields[10].isEmpty, year: Int(fields[11]))
    }
}
