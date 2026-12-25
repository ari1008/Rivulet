// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

@testable import Rivulet

extension XMLTVParser.ParseResult {
    nonisolated init(channels: [String: XMLTVParser.ParsedXMLTVChannel], programs: [String: [XMLTVParser.ParsedProgram]]) {
        self.init(channels: channels, packed: Dictionary(uniqueKeysWithValues: programs.map { id, programs in
            (id, PackedProgrammes(programs, channelId: id))
        }))
    }
}
