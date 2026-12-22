// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class RequestIdeasTests: XCTestCase {
    /// Answers by path; anything else is a 404. Counts what was asked.
    private final class FakeMDBList: @unchecked Sendable {
        var answers: [String: (Int, String)] = [:]
        private(set) var asked: [String] = []
        private let lock = NSLock()

        var client: MDBListClient {
            MDBListClient(apiKey: "k") { [self] request in
                let path = request.url!.path()
                let (status, body) = lock.withLock { asked.append(path); return answers[path] ?? (404, "{}") }
                return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }
        }
    }

    private let fake = FakeMDBList()

    override func setUp() async throws {
        fake.answers["/lists/user"] = (200, #"[{"id":7,"name":"À voir","items":2},{"id":8,"name":"Vide","items":0}]"#)
        fake.answers["/lists/7/items"] = (200, """
        {"movies":[{"id":949,"title":"Heat","release_year":1995,"mediatype":"movie"},{"id":1,"title":null}],
         "shows":[{"id":5,"title":"Dark","release_year":2017,"ids":{"tmdb":70523}}]}
        """)
        fake.answers["/lists/recommended/rising/items"] = (200, #"{"movies":[{"id":603,"title":"The Matrix"}],"shows":[]}"#)
    }

    func test_rows_startWithThePersonsListsAndLeaveOutTheOnesThatFail() async {
        let ideas = RequestIdeas()
        await ideas.load(fake.client)
        XCTAssertEqual(ideas.rows.map(\.list.path), ["lists/7/items", "lists/recommended/rising/items"])
        XCTAssertEqual(ideas.rows.first?.titles.map(\.id), [.init(type: .movie, tmdbID: 949), .init(type: .tv, tmdbID: 70523)])
        XCTAssertEqual(ideas.rows.first?.titles.map(\.year), ["1995", "2017"])
        XCTAssertNil(ideas.failure)
    }

    func test_rows_areKeptForHoursAndGoWithTheKey() async {
        let ideas = RequestIdeas()
        await ideas.load(fake.client, now: Date(timeIntervalSince1970: 0))
        let asked = fake.asked.count
        await ideas.load(fake.client, now: Date(timeIntervalSince1970: 3600))
        XCTAssertEqual(fake.asked.count, asked)
        await ideas.load(fake.client, now: Date(timeIntervalSince1970: 7 * 3600))
        XCTAssertEqual(fake.asked.count, asked * 2)
        await ideas.load(nil)
        XCTAssertTrue(ideas.rows.isEmpty)
    }

    func test_failure_keepsTheRowsShown() async {
        let ideas = RequestIdeas()
        await ideas.load(fake.client, now: Date(timeIntervalSince1970: 0))
        fake.answers["/lists/user"] = (429, "{}")
        await ideas.load(fake.client, now: Date(timeIntervalSince1970: 7 * 3600))
        XCTAssertEqual(ideas.failure, .limitReached)
        XCTAssertFalse(ideas.rows.isEmpty)
    }
}
