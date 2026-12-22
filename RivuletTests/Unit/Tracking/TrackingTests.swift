// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// Records requests and answers by path: the listed answers in turn, then the last one again.
nonisolated private final class FakeService: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [String: [(Int, String)]] = [:]
    private var recorded: [URLRequest] = []

    func answer(_ path: String, _ list: (Int, String)...) { lock.withLock { answers[path] = list } }
    var paths: [String] { lock.withLock { recorded.map { $0.url!.path() } } }
    func body(_ path: String) -> [String: Any]? {
        lock.withLock { recorded.last { $0.url!.path() == path }?.httpBody }
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    var transport: TrackingClient.Transport {
        { [self] request in
            let match: (Int, String)? = lock.withLock {
                recorded.append(request)
                let path = request.url!.path()
                guard let list = answers[path], let first = list.first else { return nil }
                if list.count > 1 { answers[path]!.removeFirst() }
                return first
            }
            guard let match else { throw URLError(.notConnectedToInternet) }
            return (Data(match.1.utf8), HTTPURLResponse(url: request.url!, statusCode: match.0, httpVersion: nil, headerFields: nil)!)
        }
    }
}

nonisolated private final class Vault: @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [TrackingService: TrackingTokens] = [:]
    var secrets: TrackingSecrets {
        TrackingSecrets(load: { s in self.lock.withLock { self.tokens[s] } },
                        save: { t, s in self.lock.withLock { self.tokens[s] = t }; return true },
                        delete: { s in self.lock.withLock { self.tokens[s] = nil } })
    }
}

private let heat = TrackedTitle(kind: .movie, title: "Heat", year: 1995, ids: .init(imdb: "tt0113277", tmdb: 949))
private let pilot = TrackedTitle(kind: .show, title: "Dark", ids: .init(tmdb: 70523),
                                 episode: .init(season: 1, number: 2, ids: .init(tvdb: 6)))
private let tokenJSON = #"{"access_token":"A2","refresh_token":"R2","expires_in":604800}"#

@MainActor
final class TrackingClientTests: XCTestCase {
    private let server = FakeService()
    private func client(_ service: TrackingService) -> TrackingClient {
        TrackingClient(service: service, clientID: "id", transport: server.transport)
    }

    private func json(_ request: URLRequest?) -> NSDictionary? {
        request?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? NSDictionary }
    }

    func test_scrobble_namesTheShowAndTheEpisode() {
        let request = client(.trakt).request(.started(12.3456), pilot, token: "T")
        XCTAssertEqual(request?.url?.absoluteString, "https://api.trakt.tv/scrobble/start")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "trakt-api-key"), "id")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "Authorization"), "Bearer T")
        XCTAssertEqual(json(request), ["progress": 12.35, "show": ["title": "Dark", "ids": ["tmdb": 70523]],
                                       "episode": ["season": 1, "number": 2, "ids": ["tvdb": 6]]])
    }

    func test_simkl_identifiesTheAppOnEveryCall() {
        let url = client(.simkl).request(.rated(8), heat, token: "T")?.url
        XCTAssertEqual(url?.path(), "/sync/ratings")
        XCTAssertTrue(url?.query()?.hasPrefix("client_id=id&app-name=rivulet&app-version=") == true)
    }

    func test_rating_isAboutTheShowNeverTheEpisode() {
        XCTAssertEqual(json(client(.simkl).request(.rated(14), pilot, token: "T")),
                       ["shows": [["title": "Dark", "ids": ["tmdb": 70523], "rating": 10]]])
    }

    func test_like_goesToTraktOnly() {
        XCTAssertEqual(client(.trakt).request(.liked(true), heat, token: "T")?.url?.path(), "/sync/favorites")
        XCTAssertEqual(client(.trakt).request(.liked(false), heat, token: "T")?.url?.path(), "/sync/favorites/remove")
        XCTAssertNil(client(.simkl).request(.liked(true), heat, token: "T"))
    }

    func test_history_nestsTheEpisodeInItsShow() {
        let date = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(json(client(.trakt).request(.watched(date), pilot, token: "T")),
                       ["shows": [["title": "Dark", "ids": ["tmdb": 70523],
                                   "seasons": [["number": 1, "episodes": [["number": 2, "watched_at": "1970-01-01T00:00:00Z"]]]]]]])
        var orphan = pilot
        orphan.ids = .init()
        XCTAssertEqual(json(client(.trakt).request(.watched(date), orphan, token: "T")),
                       ["episodes": [["ids": ["tvdb": 6], "watched_at": "1970-01-01T00:00:00Z"]]])
    }

    func test_send_seesATitleTheServiceDoesNotKnow() async {
        server.answer("/sync/ratings", (201, #"{"added":{"movies":0},"not_found":{"movies":[{"ids":{}}],"shows":[]}}"#))
        do {
            try await client(.simkl).send(.rated(8), heat, token: "T")
            XCTFail("expected unknownTitle")
        } catch { XCTAssertEqual(error as? TrackingError, .unknownTitle) }
    }

    func test_deviceSignIn_waitsForApproval() async throws {
        server.answer("/oauth2/device", (200, """
        {"device_code":"D","user_code":"AB-CD","verification_uri":"https://simkl.com/pin",
         "verification_uri_complete":"https://simkl.com/pin?user_code=AB-CD","expires_in":900,"interval":5}
        """))
        server.answer("/oauth2/token", (400, #"{"error":"authorization_pending"}"#), (400, #"{"error":"slow_down"}"#), (200, tokenJSON))
        let client = client(.simkl)
        let code = try await client.deviceCode()
        XCTAssertEqual(code.page.absoluteString, "https://simkl.com/pin?user_code=AB-CD")
        let waits = Waits()
        let tokens = try await client.tokens(for: code) { waits.add($0) }
        XCTAssertEqual(tokens.access, "A2")
        XCTAssertEqual(waits.all, [5, 5, 10])
    }

    private func codeFailure(_ service: TrackingService, _ status: Int, _ body: String) async -> TrackingError? {
        server.answer(service == .trakt ? "/oauth/device/code" : "/oauth2/device", (status, body))
        do { _ = try await client(service).deviceCode(); return nil } catch { return error as? TrackingError }
    }

    func test_deviceSignIn_tellsAnUnknownClientIDFromAnOldOne() async {
        let unknown = #"{"error":"invalid_client","error_description":"Unknown or missing client_id"}"#
        let old = #"{"error":"invalid_client","error_description":"This client_id is not enabled for OAuth 2.0"}"#
        let simkl = await codeFailure(.simkl, 401, unknown)
        XCTAssertEqual(simkl, .wrongClientID)
        let v1 = await codeFailure(.simkl, 401, old)
        XCTAssertEqual(v1, .oldClientID)
        let trakt = await codeFailure(.trakt, 401, #"{"error":"invalid_client","error_description":"client not found"}"#)
        XCTAssertEqual(trakt, .wrongClientID)
    }

    func test_deviceSignIn_doesNotBlameTheClientIDForOtherRefusals() async {
        let refused = await codeFailure(.simkl, 400, #"{"error":"invalid_request","error_description":"about id"}"#)
        XCTAssertEqual(refused, .refused(400, "invalid_request"))
        let page = await codeFailure(.simkl, 403, "<html></html>")
        XCTAssertEqual(page, .server(403))
        let down = await codeFailure(.trakt, 503, #"{"error":"unavailable"}"#)
        XCTAssertEqual(down, .server(503))
    }

    func test_deviceSignIn_simkl_saysWhenTheAppNeedsASecret() async throws {
        server.answer("/oauth2/device", (200, """
        {"device_code":"D","user_code":"AB-CD","verification_uri":"https://simkl.com/pin","expires_in":900,"interval":5}
        """))
        server.answer("/oauth2/token", (401, #"{"error":"invalid_client"}"#))
        let code = try await client(.simkl).deviceCode()
        do {
            _ = try await client(.simkl).tokens(for: code) { _ in }
            XCTFail("expected needsSecret")
        } catch { XCTAssertEqual(error as? TrackingError, .needsSecret) }
    }

    func test_clientID_losesWhatACopyBringsAlong() {
        XCTAssertEqual(TrackingClient(service: .simkl, clientID: " \u{FEFF}ab\n12\u{200B}\u{00A0}CD\t").clientID, "ab12CD")
    }

    func test_deviceSignIn_trakt_stopsWhenRefused() async throws {
        server.answer("/oauth/device/code", (200, """
        {"device_code":"D","user_code":"X","verification_url":"https://auth.trakt.tv/activate","expires_in":600,"interval":1}
        """))
        server.answer("/oauth/device/token", (400, ""), (418, ""))
        let code = try await client(.trakt).deviceCode()
        do {
            _ = try await client(.trakt).tokens(for: code) { _ in }
            XCTFail("expected denied")
        } catch { XCTAssertEqual(error as? TrackingError, .denied) }
    }
}

nonisolated private final class Waits: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [TimeInterval] = []
    func add(_ value: TimeInterval) { lock.withLock { values.append(value) } }
    var all: [TimeInterval] { lock.withLock { values } }
}

@MainActor
final class TrackingHubTests: XCTestCase {
    private let server = FakeService()
    private let vault = Vault()
    private var file: URL!

    override func setUp() async throws {
        file = .temporaryDirectory.appending(path: "tracking-\(UUID().uuidString).json")
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: file) }

    private func hub(connected: [TrackingService] = [], expiresIn: TimeInterval = 7 * 86_400) throws -> TrackingHub {
        let hub = TrackingHub(file: file, secrets: vault.secrets, transport: server.transport)
        for service in connected {
            try hub.connect(service, clientID: "id", tokens: .init(access: "A1", refresh: "R1", expires: Date() + expiresIn))
        }
        return hub
    }

    func test_opinion_reachesEveryServiceAndSurvivesARelaunch() async throws {
        server.answer("/sync/ratings", (201, "{}"))
        server.answer("/sync/favorites", (201, "{}"))
        let hub = try hub(connected: [.trakt, .simkl])
        hub.setOpinion(.init(score: 8, liked: true), of: heat)
        await hub.flush()
        XCTAssertEqual(server.paths.sorted(), ["/sync/favorites", "/sync/ratings", "/sync/ratings"])
        XCTAssertEqual(try self.hub().opinion(of: heat), .init(score: 8, liked: true))
        // The same opinion again sends nothing.
        hub.setOpinion(.init(score: 8, liked: true), of: heat)
        await hub.flush()
        XCTAssertEqual(server.paths.count, 3)
    }

    func test_offline_keepsWhatWasWatchedAndSendsItLater() async throws {
        let hub = try hub(connected: [.trakt])
        hub.send(.started(0), heat)
        hub.send(.stopped(95), heat)
        await hub.flush()
        XCTAssertEqual(hub.pendingCount, 1)
        server.answer("/sync/history", (201, "{}"))
        let relaunched = try self.hub()
        relaunched.retryPending()
        await relaunched.flush()
        XCTAssertEqual(relaunched.pendingCount, 0)
        XCTAssertEqual(server.paths.last, "/sync/history")
    }

    func test_oldToken_isRenewedOnceForAllWaiting() async throws {
        server.answer("/oauth/token", (200, tokenJSON))
        server.answer("/scrobble/start", (201, "{}"))
        server.answer("/scrobble/pause", (201, "{}"))
        let hub = try hub(connected: [.trakt], expiresIn: 60)
        hub.send(.started(1), heat)
        hub.send(.paused(2), heat)
        await hub.flush()
        XCTAssertEqual(server.paths, ["/oauth/token", "/scrobble/start", "/scrobble/pause"])
        XCTAssertEqual(vault.secrets.load(.trakt)?.refresh, "R2")
    }

    func test_revokedAccess_asksToSignInAgainAndKeepsTheRating() async throws {
        server.answer("/sync/ratings", (401, ""))
        server.answer("/oauth/token", (400, ""))
        let hub = try hub(connected: [.trakt])
        hub.setOpinion(.init(score: 10), of: heat)
        await hub.flush()
        XCTAssertTrue(hub.needsSignIn(.trakt))
        XCTAssertEqual(hub.pendingCount, 1)
        hub.disconnect(.trakt)
        XCTAssertEqual(hub.pendingCount, 0)
    }

    func test_finished_asksOnlyWithSomewhereToSendAndNoOpinionYet() throws {
        let hub = try hub()
        hub.finished(heat)
        XCTAssertNil(hub.toRate)
        try hub.connect(.simkl, clientID: "id", tokens: .init(access: "A", refresh: "R", expires: .distantFuture))
        hub.finished(pilot)
        XCTAssertEqual(hub.toRate, pilot.whole)
        hub.toRate = nil
        hub.setOpinion(.init(score: 6), of: heat)
        hub.finished(heat)
        XCTAssertNil(hub.toRate)
    }

    func test_scrobbler_sendsOneEventPerAction() async throws {
        for path in ["start", "pause", "stop"] { server.answer("/scrobble/\(path)", (201, "{}")) }
        let hub = try hub(connected: [.trakt])
        let scrobbler = PlaybackScrobbler(hub: hub)
        var movie = PlexMetadata(ratingKey: "1", type: "movie", title: "Heat")
        movie.Guid = [PlexGuid(id: "tmdb://949")]
        // A stop before anything played, heartbeats and stalls send nothing.
        scrobbler.report(.stopped, movie, playback: nil, at: 0, of: 100)
        scrobbler.report(.playing, movie, playback: nil, at: 0, of: 100)
        scrobbler.report(.playing, movie, playback: nil, at: 10, of: 100)
        scrobbler.report(.buffering, movie, playback: nil, at: 12, of: 100)
        scrobbler.report(.playing, movie, playback: nil, at: 12, of: 100)
        scrobbler.report(.paused, movie, playback: nil, at: 20, of: 100)
        scrobbler.report(.playing, movie, playback: nil, at: 20, of: 100)
        scrobbler.report(.stopped, movie, playback: nil, at: 90, of: 100)
        await scrobbler.flush()
        await hub.flush()
        XCTAssertEqual(server.paths, ["/scrobble/start", "/scrobble/pause", "/scrobble/start", "/scrobble/stop"])
        XCTAssertEqual(server.body("/scrobble/stop")?["progress"] as? Double, 90)
        XCTAssertEqual(hub.watchedMovies.map(\.title.ids.tmdb), [949])
    }

    func test_letterboxd_writesOneRowPerViewing() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let quoted = TrackedTitle(kind: .movie, title: "Me, \"You\"", ids: .init(imdb: "tt1"))
        let csv = LetterboxdExport.csv([
            WatchedMovie(title: heat, date: Date(timeIntervalSince1970: 86_400 * 2)),
            WatchedMovie(title: heat, date: Date(timeIntervalSince1970: 0)),
            WatchedMovie(title: quoted, date: Date(timeIntervalSince1970: 86_400 * 3)),
        ], score: { $0 == heat ? 7 : nil }, calendar: utc)
        XCTAssertEqual(csv, """
        tmdbID,imdbID,Title,Year,WatchedDate,Rating,Rewatch
        949,tt0113277,Heat,1995,1970-01-01,3.5,false
        949,tt0113277,Heat,1995,1970-01-03,3.5,true
        ,tt1,"Me, ""You\""",,1970-01-04,,false

        """)
    }
}
