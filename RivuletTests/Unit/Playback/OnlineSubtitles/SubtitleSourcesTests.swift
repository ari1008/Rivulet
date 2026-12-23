// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// Each source against answers shaped as its documentation shows them.
final class SubtitleSourcesTests: XCTestCase {
    private func error(_ work: () async throws -> Void) async -> SubtitleSourceError? {
        do { try await work(); return nil } catch { return error as? SubtitleSourceError }
    }

    // MARK: - SubDL

    func test_subdl_searchesByIdAndReadsTheAnswer() async throws {
        let server = FakeSubtitleServer { _ in (200, Data("""
        {"status":true,"subtitles":[
          {"release_name":"Dune.2021.1080p.BluRay.x264-SPARKS","name":"x.zip","language":"FR","url":"/subtitle/1-2.zip","hi":false,"fps":"23.976","season":0},
          {"release_name":["odd"],"url":7},
          {"release_name":"Dune.2021.WEB","lang":"english","url":"/subtitle/3-4.zip","hi":true,"fps":null,
           "unpack_files":[{"name":"Dune.srt","release_name":"Dune.2021.WEB","language":"EN","hi":true,"url":"/subtitle/3/9"}]}]}
        """.utf8)) }
        let found = try await SubDLSource(key: "k", http: server.http).search(.movie())
        XCTAssertEqual(found.map(\.fileID), ["/subtitle/1-2.zip", "/subtitle/3/9"])
        XCTAssertEqual(found.map(\.language), ["fr", "en"])
        XCTAssertEqual(found.map(\.isHearingImpaired), [false, true])
        XCTAssertEqual(found[0].framesPerSecond, 23.976)
        let sent = server.requests[0].parameters
        XCTAssertEqual(sent["imdb_id"], "tt1160419")
        XCTAssertEqual(sent["languages"], "FR,EN")
        XCTAssertNil(sent["film_name"])
        XCTAssertTrue(server.requests[0].value(forHTTPHeaderField: "User-Agent")?.hasPrefix("Tribune v") == true)
    }

    func test_subdl_takesTheEpisodeOutOfItsPack_andDropsOtherEpisodes() async throws {
        let server = FakeSubtitleServer { _ in (200, Data("""
        {"status":true,"subtitles":[
          {"release_name":"Dexter.S08","language":"FR","url":"/subtitle/1-2.zip","season":8,"episode":1,"full_season":true,"unpack_files":[
            {"name":"e1.srt","season":8,"episode":1,"language":"FR","url":"/subtitle/1/a"},
            {"name":"e2.srt","season":8,"episode":2,"language":"FR","url":"/subtitle/1/b"}]},
          {"release_name":"Dexter.S08E05","language":"FR","url":"/subtitle/5-6.zip","season":8,"episode":5}]}
        """.utf8)) }
        let found = try await SubDLSource(key: "k", http: server.http).search(.episode())
        XCTAssertEqual(found.map(\.fileID), ["/subtitle/1/b"])
    }

    func test_subdl_neverSendsTheDownloadElsewhere() async {
        let server = FakeSubtitleServer { _ in (200, srt()) }
        let source = SubDLSource(key: "k", http: server.http)
        for path in ["https://elsewhere.example/x", "@elsewhere.example/x", "x"] {
            let failure = await error { _ = try await source.download(OnlineSubtitle(source: .subdl, fileID: path, language: "fr")) }
            XCTAssertEqual(failure, .unreadable)
        }
        XCTAssertTrue(server.requests.isEmpty)
    }

    // MARK: - SubSource

    func test_subSource_findsTheSeasonThenItsSubtitles() async throws {
        let server = FakeSubtitleServer { request in
            request.url!.path().hasSuffix("/movies/search")
                ? (200, Data(#"{"success":true,"data":[{"movieId":7,"season":1},{"movieId":8,"season":8}]}"#.utf8))
                : (200, Data(#"{"success":true,"data":[{"subtitleId":12,"releaseInfo":["Dexter.S08E02.WEB-DL"],"hearingImpaired":false,"foreignParts":true,"framerate":"25","downloads":150},{"subtitleId":13,"framerate":0}]}"#.utf8))
        }
        let found = try await SubSourceSource(key: "secret", http: server.http).search(.episode())
        XCTAssertEqual(found.map(\.fileID), ["12", "13"])
        XCTAssertTrue(found[0].isForced)
        XCTAssertEqual(found[0].framesPerSecond, 25)
        XCTAssertNil(found[1].framesPerSecond)
        XCTAssertEqual(server.requests[1].parameters["movieId"], "8")
        XCTAssertEqual(server.requests[1].parameters["language"], "french")
        XCTAssertTrue(server.requests.allSatisfy { $0.value(forHTTPHeaderField: "X-API-Key") == "secret" && !$0.url!.absoluteString.contains("secret") })
    }

    // MARK: - Subvault

    func test_subvault_findsTheShowByIdAndKeepsFinishedSubtitles() async throws {
        let server = FakeSubtitleServer { request in
            request.url!.path().contains("/shows/")
                ? (200, Data(#"{"shows":[{"id":"abc","name":"Dexter","tmdbId":1405}]}"#.utf8))
                : (200, Data("""
                {"matchingSubtitles":[
                 {"subtitleId":"1","version":"NTb","completed":true,"hearingImpaired":false,"downloadCount":9,"release":"WEB-NTb, WEBRip-ION10"},
                 {"subtitleId":"2","version":"X","completed":false,"hearingImpaired":false,"downloadCount":1,"release":null}]}
                """.utf8))
        }
        let found = try await SubvaultSource(http: server.http).search(.episode())
        XCTAssertEqual(found.map(\.fileID), ["1"])
        XCTAssertEqual(found[0].releases, ["WEB-NTb", "WEBRip-ION10"])
        XCTAssertEqual(server.requests.map { $0.url!.path() }, ["/shows/external/tvdb/79349", "/subtitles/get/abc/8/2/fr"])
    }

    func test_subvault_hasNoMovies() async throws {
        let server = FakeSubtitleServer { _ in (500, Data()) }
        let found = try await SubvaultSource(http: server.http).search(.movie())
        XCTAssertTrue(found.isEmpty)
        XCTAssertTrue(server.requests.isEmpty)
    }

    // MARK: - OpenSubtitles

    private let login = SubtitleLogin(name: "ari", secret: "pass")

    func test_openSubtitles_sendsSortedParametersAndReadsTheHashMatch() async throws {
        let server = FakeSubtitleServer { _ in (200, Data("""
        {"data":[{"attributes":{"language":"fr","download_count":10,"moviehash_match":true,"from_trusted":true,"fps":23.976,
          "release":"Dune.2021","files":[{"file_id":55,"file_name":"Dune.srt"}]}},
         {"attributes":{"language":"fr","files":[{"file_id":1},{"file_id":2}]}}]}
        """.utf8)) }
        var query = SubtitleQuery.movie()
        query.fileHash = "8e245d9679d31e12"
        let found = try await OpenSubtitlesSource(appKey: "app", login: login, http: server.http, tokens: .init()).search(query)
        XCTAssertEqual(found.map(\.fileID), ["55"])
        XCTAssertTrue(found[0].matchesHash)
        XCTAssertEqual(server.requests[0].url!.query(percentEncoded: false), "imdb_id=1160419&languages=en,fr&moviehash=8e245d9679d31e12")
        XCTAssertEqual(server.requests[0].value(forHTTPHeaderField: "Api-Key"), "app")
    }

    func test_openSubtitles_signsInOnceAndAgainWhenTheTokenIsRefused() async throws {
        let refusals = Counter()
        let server = FakeSubtitleServer { request in
            switch request.url!.path() {
            case "/api/v1/login": return (200, Data(#"{"token":"t","base_url":"vip-api.opensubtitles.com"}"#.utf8))
            case "/api/v1/download":
                return refusals.next() == 1 ? (401, Data()) : (200, Data(#"{"link":"https://www.opensubtitles.com/download/x.srt"}"#.utf8))
            default: return (200, srt())
            }
        }
        let source = OpenSubtitlesSource(appKey: "app", login: login, http: server.http, tokens: .init())
        let data = try await source.download(OnlineSubtitle(source: .openSubtitles, fileID: "55", language: "fr"))
        XCTAssertEqual(data, srt())
        XCTAssertEqual(server.requests.map { $0.url!.lastPathComponent }, ["login", "download", "login", "download", "x.srt"])
        XCTAssertEqual(server.requests[1].url!.host(), "vip-api.opensubtitles.com")
        XCTAssertNil(server.requests[4].value(forHTTPHeaderField: "Authorization"))
    }

    func test_openSubtitles_keepsItsTokenOnItsOwnServers() async throws {
        let server = FakeSubtitleServer { _ in (200, Data(#"{"token":"t","base_url":"evil.example"}"#.utf8)) }
        let session = try await OpenSubtitlesSource(appKey: "app", login: login, http: server.http, tokens: .init()).signedIn()
        XCTAssertEqual(session.host, "api.opensubtitles.com")
    }

    // MARK: - Failures

    func test_failuresAreNamed() async {
        for (status, expected) in [(401, SubtitleSourceError.wrongAccount), (403, .wrongAccount), (406, .dailyLimit),
                                   (429, .tooManyRequests), (500, .server(500))] {
            let http = FakeSubtitleServer { _ in (status, Data()) }.http
            let failure = await error { _ = try await http.data(URLRequest(url: URL(string: "https://a.example")!)) }
            XCTAssertEqual(failure, expected)
        }
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func next() -> Int { lock.withLock { count += 1; return count } }
}
