// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

final class SubtitleFileTests: XCTestCase {
    private func read(_ files: [(String, Data)], _ query: SubtitleQuery? = nil) throws -> SubtitleFile {
        try SubtitleFile.read(files.map { (name: $0.0, data: $0.1) }, for: query)
    }

    func test_recognizesByContentNotByName() throws {
        XCTAssertEqual(try read([("a.txt", srt())]).format, .srt)
        XCTAssertEqual(try read([("a.srt", Data("WEBVTT\n\n00:01.000 --> 00:02.000\nHi".utf8))]).format, .vtt)
        XCTAssertEqual(try read([("a", Data("\u{FEFF}[Script Info]\nTitle: x\n[Events]".utf8))]).format, .ass)
        XCTAssertEqual(try read([("a.sup", Data([0x50, 0x47, 0, 0]))]).format, .sup)
    }

    func test_refusesWhatIsNoSubtitle() {
        for data in [Data("<!DOCTYPE html><html></html>".utf8), Data(), Data([0x50, 0x4B, 0x03, 0x04, 1, 2])] {
            XCTAssertThrowsError(try read([("a.srt", data)])) { XCTAssertEqual($0 as? SubtitleSourceError, .unreadable) }
        }
    }

    func test_oldEncodingsKeepTheirLetters() throws {
        func cues(_ line: String) -> String { "1\n00:00:01,000 --> 00:00:02,000\n\(line)\n" }
        for (language, line, encoding) in [("fr", "Tu te lèves tôt, à l’œil", String.Encoding.windowsCP1252), ("ru", "Привет", .windowsCP1251),
                                           ("pl", "Dziękuję, żółw", .windowsCP1250), ("ja", "ありがとう", .shiftJIS)] {
            let old = try XCTUnwrap(cues(line).data(using: encoding))
            let read = try SubtitleFile.read([(name: "x", data: old)], language: language, for: nil)
            XCTAssertEqual(String(data: read.data, encoding: .utf8), cues(line))
        }
    }

    func test_turnsUTF16IntoUTF8_andGuessesWithoutALanguage() throws {
        let text = "1\n00:00:01,000 --> 00:00:02,000\nL'été dernier, j'étais à la forêt, près de chez ma mère.\n"
        let wide = try read([("a.srt", Data([0xFF, 0xFE]) + text.data(using: .utf16LittleEndian)!)])
        XCTAssertEqual(String(data: wide.data, encoding: .utf8)?.contains("été dernier"), true)
        let old = text.data(using: .windowsCP1252)!
        XCTAssertEqual(String(data: try read([("a.srt", old)]).data, encoding: .utf8), text)
    }

    func test_vobSubNeedsItsPictures() throws {
        let index = Data("# VobSub index file, v7\n".utf8), pictures = Data([0, 0, 1, 0xBA])
        let pair = try read([("Film.idx", index), ("Film.sub", pictures)])
        XCTAssertEqual(pair.format, .idx)
        XCTAssertEqual(pair.pictures, pictures)
        XCTAssertThrowsError(try read([("Film.idx", index)]))
    }

    func test_picksTheEpisodeInAPack() throws {
        let zip = storedZip([("Dexter.S08E01.srt", srt("un")), ("dir/Dexter.S08E02.srt", srt("deux")), ("readme.nfo", Data("x".utf8))])
        XCTAssertEqual(try read([("pack.zip", zip)], .episode()).name, "Dexter.S08E02.srt")
    }

    func test_refusesAPackWithoutTheEpisode() {
        let zip = storedZip([("Dexter.S08E01.srt", srt()), ("Dexter.S08E03.srt", srt())])
        XCTAssertThrowsError(try read([("pack.zip", zip)], .episode()))
    }

    func test_picksTheVersionClosestToTheFile() throws {
        let zip = storedZip([("Dune.2021.WEB-DL.srt", srt()), ("Dune.2021.BluRay-SPARKS.srt", srt())])
        XCTAssertEqual(try read([("d.zip", zip)], .movie()).name, "Dune.2021.BluRay-SPARKS.srt")
    }

    /// A compressed one.
    func test_zip_inflates() throws {
        let zip = try XCTUnwrap(Data(base64Encoded: "UEsDBBQAAAAIAM4sl10XQzNxigAAAIcGAAAFAAAAYS5zcnSN1L0Jw0AQROH8qrgCJNiZkfyjQIHLcaADgfo3AhfwYKPhZR+sWtV2n6aq6vO89//ge2ifcXzHdbZmGoaGCw1XGj5o+KThi4ZvGqpwKVxiHGEdYR5hH2EgYSFhImEjYyNjI2MjYyNjI2MjYyNjI2MjY6Ngo2Cj8CeHjYKNgo2CjYKNgo2CjRZs9ANQSwECFAMUAAAACADOLJddF0MzcYoAAACHBgAABQAAAAAAAAAAAAAAgAEAAAAAYS5zcnRQSwUGAAAAAAEAAQAzAAAArQAAAAAA"))
        XCTAssertEqual(try read([("a.zip", zip)]).data, Data((0..<40).map { "\($0 + 1)\n00:00:01,000 --> 00:00:02,000\nBonjour\n\n" }.joined().utf8))
    }

    func test_zip_neverCrashesOnADamagedFile() {
        let zip = storedZip([("a.srt", srt()), ("b.srt", srt())])
        for index in zip.indices {
            for value in [UInt8(0), 0x7F, 0xFF] {
                var damaged = zip
                damaged[index] = value
                _ = try? read([("a.zip", damaged)])
            }
            _ = try? read([("a.zip", zip.prefix(index))])
        }
    }

    func test_language_fromTheTextThenFromTheName() throws {
        let french = "Je ne sais pas ce que tu veux dire. Nous devons partir maintenant avant que la police arrive."
        XCTAssertEqual(SubtitleLanguageName.detect(fileName: "Movie.en.srt", text: french), "fr")
        XCTAssertEqual(SubtitleLanguageName.detect(fileName: "Movie.2021.fr.forced.srt", text: nil), "fr")
        XCTAssertEqual(SubtitleLanguageName.detect(fileName: "Movie.fre.srt", text: nil) ?? "fr", "fr")
        XCTAssertNil(SubtitleLanguageName.detect(fileName: "Movie.srt", text: nil))
        XCTAssertEqual(try read([("a.srt", srt("<i>Bonjour</i>"))]).spokenText, "Bonjour")
    }

    func test_languageNames() {
        for name in ["FR", "fra", "French", "fr-ca"] { XCTAssertEqual(SubtitleLanguageName.alpha2(name), "fr") }
        XCTAssertEqual(SubtitleLanguageName.alpha2("BR_PT"), SubtitleLanguageName.alpha2("br"))
        XCTAssertNil(SubtitleLanguageName.alpha2(""))
    }

    // MARK: - Movie hash

    func test_movieHash_isTheSizePlusBothEnds() throws {
        let size = MovieHash.chunk * 2 + 10
        XCTAssertEqual(MovieHash.hash(size: Int64(size), head: Data(count: MovieHash.chunk), tail: Data(count: MovieHash.chunk)),
                       "000000000002000a")
        XCTAssertNil(MovieHash.hash(size: 10, head: Data(), tail: Data()))
        var movie = Data(count: size)
        movie[0] = 1
        movie[size - 1] = 0xFF
        let url = FileManager.default.temporaryDirectory.appending(path: "hash-\(UUID().uuidString)")
        try movie.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(MovieHash.local(url), "ff0000000002000b")
    }
}
