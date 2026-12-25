// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class HomeManagerTests: XCTestCase {
    private let emby = FakeSeerr(), seerr = FakeSeerr()
    private let suite = "HomeManagerTests"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        emby.respond("GET /Users/Query", #"{"Items":[\#(tom()),{"Id":"1","Name":"Ana","Policy":{"IsAdministrator":true}}],"TotalRecordCount":2}"#)
        emby.respond("GET /Users/2", tom())
        emby.respond("POST /Users/2/Policy", status: 204, "")
        emby.respond("GET /Sessions", """
        [{"Id":"a","UserName":"Tom","DeviceName":"iPad","NowPlayingItem":{"Name":"Pilot","SeriesName":"Lost","RunTimeTicks":100},
          "PlayState":{"PositionTicks":25,"IsPaused":true}},{"Id":"b","UserName":"Ana","DeviceName":"iPhone"}]
        """)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        for viewer in [nil, "ana"] { KeychainHelper.delete(ViewerKeys.key(SeerrSession.credentialKey, viewer: viewer)) }
    }

    private func tom(_ limit: Int = 0) -> String {
        #"{"Id":"2","Name":"Tom","Policy":{"IsAdministrator":false,"EnableContentDownloading":true,"SimultaneousStreamLimit":\#(limit),"BlockedTags":["x"],"NewSetting":{"keepsCase":1.5}}}"#
    }

    private func manager(seerr session: SeerrSession? = nil) -> HomeManager {
        let client = EmbyClient(baseURL: URL(string: "http://emby.local:8096")!, token: "t", transport: emby.transport)
        return HomeManager(admin: EmbyAdmin(client: client, userID: "1", serverName: "Home"),
                           seerr: session ?? SeerrSession(defaults: defaults, transport: seerr.transport))
    }

    private func signedIn(permissions: Int) async throws -> SeerrSession {
        seerr.respond("GET /settings/public", #"{"initialized":true,"applicationTitle":"Home"}"#)
        seerr.respond("GET /auth/me", #"{"id":1,"displayName":"Ana","permissions":\#(permissions)}"#)
        seerr.respond("GET /request", """
        {"results":[{"id":7,"status":1,"type":"movie","media":{"tmdbId":5,"status":2},"requestedBy":{"id":4,"displayName":"Tom"}}]}
        """)
        seerr.respond("GET /movie/5", #"{"id":5,"title":"Heat"}"#)
        let session = SeerrSession(defaults: defaults, transport: seerr.transport)
        try await session.signIn(address: "seerr.local:5055", method: .apiKey, user: "", secret: "key")
        return session
    }

    func test_load_showsUsersAndOnlyThoseWatching() async throws {
        let manager = manager()
        await manager.load()
        XCTAssertEqual(manager.users.map(\.name), ["Ana", "Tom"])
        XCTAssertEqual(manager.sessions, [ManagedSession(id: "a", userName: "Tom", device: "iPad", title: "Lost · Pilot", progress: 0.25, isPaused: true)])
        XCTAssertFalse(manager.answersRequests)
        XCTAssertNil(manager.failure)
    }

    func test_aLimitIsSentWithEveryOtherSettingAsItWas() async throws {
        let manager = manager()
        await manager.load()
        // Changed by another device since the page loaded.
        emby.respond("GET /Users/2", tom(4))
        let user = try XCTUnwrap(manager.users.last)
        try await manager.set(.downloads, false, for: user)
        let sent = try XCTUnwrap(emby.requests.last { $0.httpMethod == "POST" }?.httpBody)
        let policy = try JSONDecoder().decode([String: AnyJSON].self, from: sent)
        XCTAssertEqual(policy, ["IsAdministrator": .bool(false), "EnableContentDownloading": .bool(false), "SimultaneousStreamLimit": .int(4),
                                "BlockedTags": .array([.string("x")]), "NewSetting": .object(["keepsCase": .double(1.5)])])
        XCTAssertEqual(manager.users.last?.streamLimit, 4)
        XCTAssertEqual(manager.users.last?.allows(.downloads), false)
    }

    func test_anAdministratorIsNeverLimited() async throws {
        let manager = manager()
        await manager.load()
        let admin = try XCTUnwrap(manager.users.first)
        do {
            try await manager.setDisabled(true, for: admin)
            XCTFail("an administrator was shut out")
        } catch {}
        XCTAssertFalse(emby.requests.contains { $0.httpMethod == "POST" })
    }

    func test_anAccountWithoutItsPasswordIsNotKept() async throws {
        emby.respond("POST /Users/New", #"{"Id":"9","Name":"Lea"}"#)
        emby.respond("POST /Users/9/Password", status: 500)
        emby.respond("DELETE /Users/9", status: 204, "")
        do {
            try await manager().addUser("Lea", password: "secret")
            XCTFail("kept without a password")
        } catch {}
        XCTAssertEqual(emby.requests.last?.httpMethod, "DELETE")
    }

    func test_requests_areAnsweredByAnAccountThatMayDoIt() async throws {
        let manager = manager(seerr: try await signedIn(permissions: 16))
        await manager.load()
        let pending = try XCTUnwrap(manager.pending.first)
        XCTAssertEqual(pending.request.requestedBy?.displayName, "Tom")
        seerr.respond("POST /request/7/approve")
        try await manager.answer(pending, accept: true)
        XCTAssertTrue(manager.pending.isEmpty)
    }

    func test_requests_areNotOfferedToAnAccountThatMayOnlyAsk() async throws {
        let manager = manager(seerr: try await signedIn(permissions: 32))
        await manager.load()
        XCTAssertFalse(manager.answersRequests)
        XCTAssertTrue(manager.pending.isEmpty)
    }

    func test_eachPersonHasTheirOwnSeerrAccount() async throws {
        let session = try await signedIn(permissions: 2)
        session.use(viewer: "ana")
        XCTAssertNil(session.account, "the first person's account would ask in their name")
        XCTAssertEqual(session.homeServer?.absoluteString, "http://seerr.local:5055")
        seerr.respond("GET /auth/me", #"{"id":4,"displayName":"Tom"}"#)
        try await session.signIn(address: "seerr.local:5055", method: .apiKey, user: "", secret: "other")
        XCTAssertEqual(session.syncBody?.account.userID, 1, "iCloud keeps the first person's")
        session.signOut()
        session.use(viewer: nil)
        XCTAssertEqual(session.account?.userID, 1)
    }
}
