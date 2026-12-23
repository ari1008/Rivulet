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
        let refusing = SubtitleAccounts(http: FakeSubtitleServer { _ in (403, Data()) }.http)
        do { try await refusing.connect(.subdl, key: "bad"); XCTFail("accepted") } catch {
            XCTAssertEqual(error as? SubtitleSourceError, .wrongAccount)
        }
        XCTAssertNil(refusing.logins[.subdl])

        let server = FakeSubtitleServer { _ in (200, Data("{}".utf8)) }
        let accounts = SubtitleAccounts(http: server.http)
        XCTAssertEqual(accounts.sources.map(\.kind), [.subvault])
        try await accounts.connect(.subdl, key: " key \n")
        XCTAssertEqual(server.requests[0].value(forHTTPHeaderField: "X-API-Key"), "key")
        XCTAssertEqual(SubtitleAccounts(http: server.http).sources.map(\.kind), [.subvault, .subdl])
        accounts.disconnect(.subdl)
        XCTAssertEqual(SubtitleAccounts(http: server.http).sources.map(\.kind), [.subvault])
    }

    func test_openSubtitlesSignsInWithItsKeyNameAndPassword() async throws {
        let server = FakeSubtitleServer { _ in (200, Data(#"{"token":"t"}"#.utf8)) }
        let accounts = SubtitleAccounts(http: server.http)
        try await accounts.connect(.openSubtitles, key: "app ", name: "ari", password: " pass ")
        XCTAssertEqual(server.requests[0].value(forHTTPHeaderField: "Api-Key"), "app")
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: XCTUnwrap(server.requests[0].httpBody)),
                       ["username": "ari", "password": " pass "])
        XCTAssertEqual(SubtitleAccounts(http: server.http).sources.map(\.kind), [.subvault, .openSubtitles])
    }

    private func entry(_ id: String, _ login: SubtitleLogin) -> SyncedAccounts.Entry {
        .init(id: id, kind: "subtitles", identity: nil, updatedAt: Date(), deleted: false, body: SyncBodies.encode(login))
    }

    func test_everyAccountTravelsThroughICloudOnItsOwn() async {
        let accounts = SubtitleAccounts(http: FakeSubtitleServer { _ in (200, Data(#"{"token":"t"}"#.utf8)) }.http)
        let kind = SyncedAccountKind.subtitles(accounts)
        let full = SubtitleLogin(key: "app", name: "ana", password: " pass ")
        for entry in [entry("subtitles:subdl", .init(key: "k")), entry("subtitles:openSubtitles", full)] {
            let outcome = await kind.adopt(entry)
            XCTAssertEqual(outcome, .adopted)
        }
        let exports = await kind.export()
        XCTAssertEqual(Set(exports.map(\.id)), ["subtitles:subdl", "subtitles:openSubtitles"])
        XCTAssertEqual(SyncBodies.decode(SubtitleLogin.self, exports.first { $0.id == "subtitles:openSubtitles" }?.body), full)
        XCTAssertTrue(exports.allSatisfy { AccountSyncCoordinator.kind(of: $0.id) == $0.kind })

        await kind.remove(entry("subtitles:subdl", .init(key: "k")))
        XCTAssertEqual(accounts.logins, [.openSubtitles: full])
        let unknown = await kind.adopt(entry("subtitles:later", full))
        XCTAssertEqual(unknown, .refused)
        // Its token is kept for the whole run.
        accounts.disconnect(.openSubtitles)
    }

    func test_anAccountFromICloudReplacesTheOneHereOnlyIfItWorks() async throws {
        try await SubtitleAccounts(http: FakeSubtitleServer { _ in (200, Data("{}".utf8)) }.http).connect(.subdl, key: "mine")
        for (status, expected) in [(403, AdoptOutcome.refused), (503, .unavailable)] {
            let accounts = SubtitleAccounts(http: FakeSubtitleServer { _ in (status, Data()) }.http)
            let outcome = await accounts.adopt(.subdl, SubtitleLogin(key: "theirs"))
            XCTAssertEqual(outcome, expected)
            XCTAssertEqual(accounts.logins[.subdl], SubtitleLogin(key: "mine"))
        }
    }
}
