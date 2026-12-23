// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class SubtitleAccountsTests: XCTestCase {
    private func clean() { SubtitleSourceKind.allCases.forEach { KeychainHelper.delete("subtitles.\($0.rawValue)") } }
    override func setUp() async throws { clean() }
    override func tearDown() async throws { clean() }

    func test_savesAKeyOnlyOnceTheServiceAcceptsIt() async throws {
        let refusing = SubtitleAccounts(http: FakeSubtitleServer { _ in (403, Data()) }.http, openSubtitlesKey: nil)
        do { try await refusing.connect(.subdl, secret: "bad"); XCTFail("accepted") } catch {
            XCTAssertEqual(error as? SubtitleSourceError, .wrongAccount)
        }
        XCTAssertNil(refusing.logins[.subdl])

        let server = FakeSubtitleServer { _ in (200, Data("{}".utf8)) }
        let accounts = SubtitleAccounts(http: server.http, openSubtitlesKey: nil)
        XCTAssertEqual(accounts.sources.map(\.kind), [.subvault])
        try await accounts.connect(.subdl, secret: " key \n")
        XCTAssertEqual(server.requests[0].value(forHTTPHeaderField: "X-API-Key"), "key")
        XCTAssertEqual(SubtitleAccounts(http: server.http, openSubtitlesKey: nil).sources.map(\.kind), [.subvault, .subdl])
        accounts.disconnect(.subdl)
        XCTAssertEqual(SubtitleAccounts(http: server.http, openSubtitlesKey: nil).sources.map(\.kind), [.subvault])
    }

    func test_openSubtitlesNeedsTheAppKeyAndTheAccount() async throws {
        let http = FakeSubtitleServer { _ in (200, Data(#"{"token":"t"}"#.utf8)) }.http
        let accounts = SubtitleAccounts(http: http, openSubtitlesKey: "app")
        try await accounts.connect(.openSubtitles, name: "ari", secret: "pass")
        XCTAssertEqual(accounts.sources.map(\.kind), [.subvault, .openSubtitles])
        XCTAssertEqual(SubtitleAccounts(http: http, openSubtitlesKey: nil).sources.map(\.kind), [.subvault])
    }
}
