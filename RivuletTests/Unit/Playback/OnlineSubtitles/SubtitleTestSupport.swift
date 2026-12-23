// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
@testable import Rivulet

/// Answers requests from a table, and keeps them for the test to read.
final class FakeSubtitleServer: @unchecked Sendable {
    typealias Answer = (status: Int, body: Data)
    private let lock = NSLock()
    private var log: [URLRequest] = []
    private let answer: @Sendable (URLRequest) -> Answer

    init(_ answer: @escaping @Sendable (URLRequest) -> Answer) { self.answer = answer }

    var requests: [URLRequest] { lock.withLock { log } }

    var http: SubtitleHTTP {
        SubtitleHTTP { [self] request in
            lock.withLock { log.append(request) }
            let (status, body) = answer(request)
            return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }
}

extension URLRequest {
    /// "name=value" pairs of the address.
    var parameters: [String: String] {
        let items = URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
    }
}

extension SubtitleQuery {
    static func movie(file: String? = "Dune.2021.1080p.BluRay.x264-SPARKS.mkv", languages: [String] = ["fr", "en"]) -> SubtitleQuery {
        SubtitleQuery(title: TrackedTitle(kind: .movie, title: "Dune", year: 2021, ids: .init(imdb: "tt1160419", tmdb: 438631)),
                      fileName: file, languages: languages)
    }

    static func episode(file: String? = "Dexter.S08E02.1080p.WEB-DL.DD5.1.H.264-NTb.mkv", languages: [String] = ["fr"]) -> SubtitleQuery {
        SubtitleQuery(title: TrackedTitle(kind: .show, title: "Dexter", year: 2006, ids: .init(imdb: "tt0773262", tmdb: 1405, tvdb: 79349),
                                          episode: .init(season: 8, number: 2, ids: .init())),
                      fileName: file, languages: languages)
    }
}

func srt(_ line: String = "Bonjour") -> Data { Data("1\n00:00:01,000 --> 00:00:02,000\n\(line)\n".utf8) }

/// A zip with stored (not compressed) files.
func storedZip(_ files: [(String, Data)]) -> Data {
    // Each field is its value and its width in bytes.
    func fields(_ list: (Int, Int)...) -> Data {
        Data(list.flatMap { value, width in (0..<width).map { UInt8(value >> (8 * $0) & 255) } })
    }
    var body = Data()
    var directory = Data()
    for (name, data) in files {
        let sizes = fields((0, 4), (data.count, 4), (data.count, 4), (name.utf8.count, 2), (0, 2))
        directory.append(fields((0x0201_4B50, 4), (20, 2), (20, 2), (0, 2), (0, 2), (0, 4)))
        directory.append(sizes)
        directory.append(fields((0, 2), (0, 2), (0, 2), (0, 4), (body.count, 4)))
        directory.append(Data(name.utf8))
        body.append(fields((0x0403_4B50, 4), (20, 2), (0, 2), (0, 2), (0, 4)))
        body.append(sizes)
        body.append(Data(name.utf8))
        body.append(data)
    }
    let end = fields((0x0605_4B50, 4), (0, 2), (0, 2), (files.count, 2), (files.count, 2), (directory.count, 4), (body.count, 4), (0, 2))
    return body + directory + end
}
