// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

nonisolated enum SeerrError: Error, Equatable, Sendable {
    case unreachable
    case untrustedCertificate
    /// Something answered, but not a Seerr that has been set up.
    case notSeerr
    case wrongCredentials
    /// The server has this way of signing in turned off.
    case signInDisabled
    /// The saved sign-in has expired or was revoked.
    case signedOut
    case notAllowed
    case quotaReached
    case alreadyRequested
    case nothingToRequest
    case server(String?)
}

extension SeerrError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .unreachable: String(localized: "Couldn't reach the server.")
        case .untrustedCertificate: String(localized: "The server's certificate isn't trusted.")
        case .notSeerr: String(localized: "There is no Seerr server ready at this address.")
        case .wrongCredentials: String(localized: "The server didn't accept the sign-in.")
        case .signInDisabled: String(localized: "This way of signing in is turned off on your Seerr server.")
        case .signedOut: String(localized: "Your Seerr sign-in has expired. Sign in again in Account.")
        case .notAllowed: String(localized: "Your Seerr account isn't allowed to do this.")
        case .quotaReached: String(localized: "You've reached your request limit.")
        case .alreadyRequested: String(localized: "This title has already been requested.")
        case .nothingToRequest: String(localized: "There are no seasons left to request.")
        case .server: String(localized: "Seerr couldn't complete this. Try again in a moment.")
        }
    }
}

/// What a signed-in request carries.
nonisolated enum SeerrCredential: Equatable, Sendable {
    /// The value of Seerr's session cookie.
    case session(String)
    /// The server's API key, which acts as its owner.
    case apiKey(String)
}

/// Transport for one Seerr server: its paths, the sign-in every call carries, and its failures as `SeerrError`.
nonisolated struct SeerrClient: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// The curated lists on the Requests page, in page order.
    enum Shelf: String, CaseIterable, Identifiable, Sendable {
        case trending = "discover/trending"
        case popularMovies = "discover/movies"
        case popularShows = "discover/tv"
        case upcomingMovies = "discover/movies/upcoming"
        case upcomingShows = "discover/tv/upcoming"
        var id: Self { self }
    }

    private static let cookieName = "connect.sid"

    let baseURL: URL
    var credential: SeerrCredential?
    var transport: Transport = { try await SeerrClient.session.data(for: $0) }

    /// Keeps no cookies of its own: the session cookie is the credential, stored in the Keychain.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        return URLSession(configuration: config)
    }()

    // MARK: - Sign in

    /// The server's public settings, and the address that answered: a redirect to HTTPS would turn a later POST into a GET.
    func serverInfo() async throws -> (info: SeerrServerInfo, baseURL: URL) {
        let path = "settings/public"
        let (data, response) = try await raw("GET", path)
        guard response.statusCode == 200, let info = try? JSONDecoder().decode(SeerrServerInfo.self, from: data),
              info.initialized else { throw SeerrError.notSeerr }
        return (info, Self.base(of: response.url, removing: "/api/v1/" + path) ?? baseURL)
    }

    /// Signs in with the media server's account (Jellyfin or Emby), as Seerr's own sign-in page does.
    func signIn(mediaServerUser username: String, password: String) async throws -> (user: SeerrUser, credential: SeerrCredential) {
        try await signIn("auth/jellyfin", ["username": username, "password": password])
    }

    /// Signs in with an account made in Seerr.
    func signIn(email: String, password: String) async throws -> (user: SeerrUser, credential: SeerrCredential) {
        try await signIn("auth/local", ["email": email, "password": password])
    }

    private func signIn(_ path: String, _ body: [String: String]) async throws -> (user: SeerrUser, credential: SeerrCredential) {
        let (data, response) = try await raw("POST", path, body: try JSONEncoder().encode(body))
        guard response.statusCode == 200 else {
            let message = Self.message(data)
            if message?.localizedCaseInsensitiveContains("disabled") == true { throw SeerrError.signInDisabled }
            if [401, 403].contains(response.statusCode) || message == "INVALID_CREDENTIALS" { throw SeerrError.wrongCredentials }
            throw SeerrError.server(message)
        }
        guard let user = try? JSONDecoder().decode(SeerrUser.self, from: data),
              let session = Self.sessionCookie(response) else { throw SeerrError.server(nil) }
        return (user, .session(session))
    }

    func currentUser() async throws -> SeerrUser { try await get("auth/me") }

    func signOut() async { _ = try? await raw("POST", "auth/logout") }

    // MARK: - Titles

    func search(_ text: String, page: Int = 1) async throws -> SeerrTitlePage {
        try await get("search", ["query": text, "page": "\(page)", "language": Self.language])
    }

    func shelf(_ shelf: Shelf, page: Int = 1) async throws -> SeerrTitlePage {
        try await get(shelf.rawValue, ["page": "\(page)", "language": Self.language])
    }

    func title(_ id: SeerrTitle.ID) async throws -> SeerrTitle {
        let decoder = JSONDecoder()
        decoder.userInfo[.seerrMediaType] = id.type
        return try await get("\(id.type.rawValue)/\(id.tmdbID)", ["language": Self.language], decoder: decoder)
    }

    /// Rotten Tomatoes, and for a movie IMDb, as Seerr's own title page shows them.
    func ratings(_ id: SeerrTitle.ID) async throws -> [MediaRating] {
        nonisolated struct Score: Decodable { let criticsScore: Double?; let audienceScore: Double? }
        nonisolated struct Combined: Decodable { let rt: Score?; let imdb: Score? }
        let tomatoes: Score?, imdb: Score?
        switch id.type {
        case .movie:
            let both: Combined = try await get("movie/\(id.tmdbID)/ratingscombined")
            (tomatoes, imdb) = (both.rt, both.imdb)
        case .tv:
            (tomatoes, imdb) = (try await get("tv/\(id.tmdbID)/ratings"), nil)
        }
        return MediaRating.ordered([
            MediaRating((tomatoes?.criticsScore).map { $0 / 10 }, source: .rottenTomatoes),
            MediaRating((tomatoes?.audienceScore).map { $0 / 10 }, source: .rottenTomatoesAudience),
            MediaRating(imdb?.criticsScore, source: .imdb)
        ])
    }

    // MARK: - Requests

    /// Newest first. `user` keeps to one person's: an administrator would otherwise see everyone's.
    func requests(by user: Int, take: Int = 40) async throws -> [SeerrRequest] {
        let page: SeerrRequestPage = try await get(
            "request", ["take": "\(take)", "skip": "0", "sort": "added", "filter": "all", "requestedBy": "\(user)"])
        return page.results
    }

    /// Everyone's requests that wait for an answer, oldest first. For an account that may answer them.
    func pendingRequests(take: Int = 40) async throws -> [SeerrRequest] {
        let page: SeerrRequestPage = try await get("request", ["take": "\(take)", "skip": "0", "sort": "added", "filter": "pending"])
        return page.results.reversed()
    }

    func answer(requestID: Int, accept: Bool) async throws {
        let (data, response) = try await raw("POST", "request/\(requestID)/\(accept ? "approve" : "decline")")
        guard response.statusCode == 200 else { throw await failure(data, response) }
    }

    /// The titles behind some requests, which Seerr only names by id. Those it can't read are left out.
    func titles(_ ids: Set<SeerrTitle.ID>) async -> [SeerrTitle.ID: SeerrTitle] {
        await withTaskGroup(of: SeerrTitle?.self) { group in
            for id in ids { group.addTask { try? await title(id) } }
            return await group.reduce(into: [:]) { if let title = $1 { $0[title.id] = title } }
        }
    }

    /// Asks for a movie, or for the given seasons of a show.
    func request(_ id: SeerrTitle.ID, seasons: [Int] = []) async throws {
        nonisolated struct Body: Encodable {
            let mediaType: SeerrMediaType
            let mediaId: Int
            let seasons: [Int]?
        }
        let body = Body(mediaType: id.type, mediaId: id.tmdbID, seasons: id.type == .tv ? seasons : nil)
        let (data, response) = try await raw("POST", "request", body: try JSONEncoder().encode(body))
        switch response.statusCode {
        case 201: return
        // Seerr answers 202 when every season asked for is already on its way.
        case 202: throw SeerrError.nothingToRequest
        case 409: throw SeerrError.alreadyRequested
        case 403 where Self.message(data)?.localizedCaseInsensitiveContains("quota") == true: throw SeerrError.quotaReached
        default: throw await failure(data, response)
        }
    }

    func cancel(requestID: Int) async throws {
        let (data, response) = try await raw("DELETE", "request/\(requestID)")
        guard response.statusCode == 204 else { throw await failure(data, response) }
    }

    // MARK: - Transport

    private func get<T: Decodable>(_ path: String, _ query: [String: String] = [:],
                                   decoder: JSONDecoder = JSONDecoder()) async throws -> T {
        let (data, response) = try await raw("GET", path, query: query)
        guard response.statusCode == 200 else { throw await failure(data, response) }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw SeerrError.server(nil)
        }
    }

    /// Seerr answers 403 both to a stranger and to a person without the permission; asking who is signed in tells them apart.
    private func failure(_ data: Data, _ response: HTTPURLResponse) async -> SeerrError {
        switch response.statusCode {
        case 401: return .signedOut
        case 403:
            guard let (_, me) = try? await raw("GET", "auth/me") else { return .notAllowed }
            return [401, 403].contains(me.statusCode) ? .signedOut : .notAllowed
        default: return .server(Self.message(data))
        }
    }

    private func raw(_ method: String, _ path: String, query: [String: String] = [:],
                     body: Data? = nil) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: Self.url(baseURL, path, query))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        switch credential {
        case .session(let value): request.setValue("\(Self.cookieName)=\(value)", forHTTPHeaderField: "Cookie")
        case .apiKey(let key): request.setValue(key, forHTTPHeaderField: "X-Api-Key")
        case nil: break
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        do {
            let (data, response) = try await transport(request)
            guard let response = response as? HTTPURLResponse else { throw SeerrError.unreachable }
            return (data, response)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError where Self.certificateFailures.contains(error.code) {
            throw SeerrError.untrustedCertificate
        } catch is URLError {
            throw SeerrError.unreachable
        }
    }

    private static let certificateFailures: Set<URLError.Code> = [
        .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .serverCertificateHasBadDate, .serverCertificateNotYetValid
    ]

    /// Seerr validates its query strictly: every reserved character in a value has to be escaped.
    static func url(_ base: URL, _ path: String, _ query: [String: String]) -> URL {
        let full = base.appending(path: "api/v1/" + path)
        guard !query.isEmpty, var components = URLComponents(url: full, resolvingAgainstBaseURL: false) else { return full }
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        components.percentEncodedQuery = query.sorted { $0.key < $1.key }.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "")"
        }.joined(separator: "&")
        return components.url ?? full
    }

    private static func base(of url: URL?, removing suffix: String) -> URL? {
        guard let string = url?.absoluteString, string.hasSuffix(suffix) else { return nil }
        return URL(string: String(string.dropLast(suffix.count)))
    }

    private static func sessionCookie(_ response: HTTPURLResponse) -> String? {
        guard let url = response.url, let header = response.value(forHTTPHeaderField: "Set-Cookie") else { return nil }
        return HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: url)
            .first { $0.name == cookieName }?.value
    }

    private static func message(_ data: Data) -> String? {
        nonisolated struct Failure: Decodable { let message: String?; let error: String? }
        let failure = try? JSONDecoder().decode(Failure.self, from: data)
        return failure?.message ?? failure?.error
    }

    /// Titles and descriptions come in the app's language.
    private static var language: String { Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "en" }
}
