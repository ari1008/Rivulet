// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class OwnServicesSyncTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "OwnServicesSyncTests"

    override func setUp() async throws {
        guard KeychainHelper.get(SeerrSession.credentialKey) == nil, KeychainHelper.get(MDBListAccount.keychainKey) == nil else {
            throw XCTSkip("a Seerr or MDBList account exists on this simulator")
        }
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults?.removePersistentDomain(forName: suite)
        KeychainHelper.delete(SeerrSession.credentialKey)
        KeychainHelper.delete(MDBListAccount.keychainKey)
    }

    private nonisolated static func answer(_ status: Int, _ body: String = "{}") -> SeerrClient.Transport {
        { request in (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!) }
    }

    private func entry(_ id: String, _ body: some Encodable) -> SyncedAccounts.Entry {
        .init(id: id, kind: id, identity: nil, updatedAt: Date(), deleted: false, body: SyncBodies.encode(body))
    }

    private let seerr = SeerrSession.SyncBody(
        account: .init(serverURL: URL(string: "http://seerr.invalid:5055")!, serverName: "Home", userID: 4, userName: "Ana"),
        credential: SeerrCredential.apiKey("k").stored)

    func test_seerrTravelsWithItsCredential() async {
        let session = SeerrSession(defaults: defaults, transport: Self.answer(200, #"{"id":4,"displayName":"Ana"}"#))
        let kind = SyncedAccountKind.seerr(session)
        let outcome = await kind.adopt(entry("seerr", seerr))
        XCTAssertEqual(outcome, .adopted)
        XCTAssertEqual(session.account, seerr.account)
        let exports = await kind.export()
        XCTAssertEqual(SyncBodies.decode(SeerrSession.SyncBody.self, exports.first?.body), seerr)
        XCTAssertTrue(SeerrSession(defaults: defaults).isSignedIn, "kept for the next launch")

        await kind.remove(entry("seerr", seerr))
        XCTAssertFalse(session.isSignedIn)
    }

    func test_aRefusedSeerrIsNotKeptAndAnUnreachableOneWaits() async {
        let refusing = SeerrSession(defaults: defaults, transport: Self.answer(401))
        let refused = await refusing.adopt(seerr)
        XCTAssertEqual(refused, .refused)
        XCTAssertFalse(refusing.isSignedIn)
        let offline = SeerrSession(defaults: defaults, transport: { _ in throw URLError(.notConnectedToInternet) })
        let waiting = await offline.adopt(seerr)
        XCTAssertEqual(waiting, .unavailable)
        XCTAssertFalse(offline.isSignedIn)
    }

    func test_theMDBListKeyTravels() async {
        let account = MDBListAccount(transport: Self.answer(200, #"{"name":"Ana"}"#))
        let kind = SyncedAccountKind.mdblist(account)
        let outcome = await kind.adopt(entry("mdblist", ["key": "abc"]))
        XCTAssertEqual(outcome, .adopted)
        XCTAssertEqual(account.apiKey, "abc")
        await kind.remove(entry("mdblist", ["key": "abc"]))
        XCTAssertFalse(account.isConnected)

        let refused = await MDBListAccount(transport: Self.answer(403)).adopt("abc")
        XCTAssertEqual(refused, .refused)
    }
}
