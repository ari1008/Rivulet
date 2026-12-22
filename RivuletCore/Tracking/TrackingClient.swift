// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The services that keep a watch history the app can write to.
nonisolated enum TrackingService: String, CaseIterable, Codable, Identifiable, Sendable {
    case trakt, simkl

    var id: String { rawValue }

    var name: String {
        switch self {
        case .trakt: "Trakt"
        case .simkl: "Simkl"
        }
    }

    /// Where a person makes the app registration whose client ID the app signs in with.
    var registrationURL: URL {
        switch self {
        case .trakt: URL(string: "https://developer.trakt.tv/apps")!
        case .simkl: URL(string: "https://simkl.com/settings/developer/")!
        }
    }

    /// Simkl has no like, only scores.
    var hasLikes: Bool { self == .trakt }
}

nonisolated enum TrackingError: Error, Equatable, LocalizedError {
    case unreachable
    case wrongClientID
    /// Simkl's first kind of app, which can't sign in this way and can't be converted.
    case oldClientID
    /// The app was registered as a server, which has to send a secret this app never asks for.
    case needsSecret
    /// Any other refusal, with the service's own short code for it.
    case refused(Int, String)
    case codeExpired
    case denied
    case signedOut
    /// The service doesn't know the title, so sending it again changes nothing.
    case unknownTitle
    case server(Int)

    var errorDescription: String? {
        switch self {
        case .unreachable: String(localized: "The service can't be reached. Check your connection.")
        case .wrongClientID: String(localized: "The service doesn't know this client ID. Copy the client ID again, not the client secret.")
        case .oldClientID: String(localized: "This client ID is from an old AUTH V1 app. Create a new app with AUTH V2, then paste its client ID.")
        case .needsSecret: String(localized: "This app was created for servers and needs a secret. Create another one of the type “TV, devices & command line”.")
        case .refused(let status, let reason): String(localized: "The service refused: \(reason) (\(status)).")
        case .codeExpired: String(localized: "The code has expired. Try again.")
        case .denied: String(localized: "The sign-in was refused.")
        case .signedOut: String(localized: "Sign in again.")
        case .unknownTitle: String(localized: "The service doesn't know this title.")
        case .server(let status): String(localized: "The service answered with an error (\(status)).")
        }
    }

    /// Worth keeping for later: the same request may go through next time.
    var isTemporary: Bool {
        switch self {
        case .unreachable, .signedOut: true
        case .server(let status): status == 429 || status >= 500
        default: false
        }
    }
}

nonisolated struct TrackingTokens: Codable, Equatable, Sendable {
    let access: String
    let refresh: String
    let expires: Date

    /// A day early, so a film started now doesn't outlive its token.
    func needsRefresh(at now: Date) -> Bool { now > expires.addingTimeInterval(-86_400) }
}

/// The code a person types, or opens, on the service's site.
nonisolated struct TrackingDeviceCode: Equatable, Sendable {
    let deviceCode: String
    let userCode: String
    let page: URL
    let expires: Date
    let interval: TimeInterval
}

nonisolated enum TrackingEvent: Codable, Hashable, Sendable {
    /// Percent played, 0 to 100. A stop at 80 or more counts as watched, on both services.
    case started(Double)
    case paused(Double)
    case stopped(Double)
    case watched(Date)
    /// 1 to 10.
    case rated(Int)
    case unrated
    case liked(Bool)
}

/// One service's API. Holds no state: `TrackingHub` owns accounts and tokens.
nonisolated struct TrackingClient: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    let service: TrackingService
    /// Without the spaces, line breaks and invisible characters a copy can bring along, even in its middle.
    let clientID: String
    var transport: Transport = { try await URLSession.shared.data(for: $0) }
    var now: @Sendable () -> Date = { Date() }

    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"

    init(service: TrackingService, clientID: String, transport: Transport? = nil) {
        self.service = service
        self.clientID = Self.cleaned(clientID)
        if let transport { self.transport = transport }
    }

    static func cleaned(_ clientID: String) -> String {
        String(clientID.unicodeScalars.filter { $0.properties.generalCategory != .format && !$0.properties.isWhitespace
            && $0.properties.generalCategory != .control })
    }

    // MARK: - Sign in

    func deviceCode() async throws -> TrackingDeviceCode {
        let (data, status) = try await send(authRequest(service == .trakt ? "/oauth/device/code" : "/oauth2/device", [
            "client_id": clientID,
            "scope": service == .simkl ? "media:read media:write" : nil,
        ]))
        guard status == 200 else { throw Self.refusal(data, status) }
        struct Answer: Decodable {
            let device_code: String
            let user_code: String
            let verification_url: String?
            let verification_uri: String?
            let verification_uri_complete: String?
            let expires_in: Double
            let interval: Double?
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data),
              let page = [answer.verification_uri_complete, answer.verification_url, answer.verification_uri]
                .compactMap({ $0 }).compactMap(URL.init(string:)).first(where: { $0.scheme == "https" })
        else { throw TrackingError.server(status) }
        return TrackingDeviceCode(deviceCode: answer.device_code, userCode: answer.user_code, page: page,
                                  expires: now().addingTimeInterval(answer.expires_in), interval: max(answer.interval ?? 5, 1))
    }

    /// Waits for the person to approve, asking no faster than the service allows.
    func tokens(for code: TrackingDeviceCode, sleep: @Sendable (TimeInterval) async throws -> Void = {
        try await Task.sleep(for: .seconds($0))
    }) async throws -> TrackingTokens {
        var interval = code.interval
        while now() < code.expires {
            try await sleep(interval)
            do {
                if let tokens = try await poll(code, slowDown: { interval += 5 }) { return tokens }
            } catch TrackingError.unreachable {
                // Approving happens in another app, which can cut this one's connection for a moment.
                continue
            }
        }
        throw TrackingError.codeExpired
    }

    /// Nil while the person hasn't approved.
    private func poll(_ code: TrackingDeviceCode, slowDown: () -> Void) async throws -> TrackingTokens? {
        switch service {
        case .trakt:
            let (data, status) = try await send(authRequest("/oauth/device/token", ["code": code.deviceCode, "client_id": clientID]))
            switch status {
            case 200: return try tokens(from: data)
            case 400: return nil
            case 429: slowDown(); return nil
            case 418: throw TrackingError.denied
            case 404, 409, 410: throw TrackingError.codeExpired
            case 500...: return nil
            default: throw Self.refusal(data, status)
            }
        case .simkl:
            let (data, status) = try await send(authRequest("/oauth2/token", [
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
                "client_id": clientID, "device_code": code.deviceCode,
            ]))
            if status == 200 { return try tokens(from: data) }
            switch Failure(data)?.error {
            case "authorization_pending": return nil
            case "slow_down": slowDown(); return nil
            case "expired_token": throw TrackingError.codeExpired
            // The same client ID was good enough for the code, so only the secret is missing.
            case "invalid_client": throw TrackingError.needsSecret
            default:
                if status >= 500 { return nil }
                throw Self.refusal(data, status)
            }
        }
    }

    func refresh(_ tokens: TrackingTokens) async throws -> TrackingTokens {
        let (data, status) = try await send(authRequest(service == .trakt ? "/oauth/token" : "/oauth2/token", [
            "grant_type": "refresh_token", "refresh_token": tokens.refresh, "client_id": clientID,
            "redirect_uri": service == .trakt ? "urn:ietf:wg:oauth:2.0:oob" : nil,
        ]))
        switch status {
        case 200: return try self.tokens(from: data)
        case 400, 401, 403: throw TrackingError.signedOut
        default: throw TrackingError.server(status)
        }
    }

    func revoke(_ tokens: TrackingTokens) async {
        _ = try? await send(authRequest(service == .trakt ? "/oauth/revoke" : "/oauth2/revoke",
                                        ["token": tokens.access, "client_id": clientID]))
    }

    private func tokens(from data: Data) throws -> TrackingTokens {
        struct Answer: Decodable {
            let access_token: String
            let refresh_token: String
            let expires_in: Double
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw TrackingError.server(200) }
        return TrackingTokens(access: answer.access_token, refresh: answer.refresh_token,
                              expires: now().addingTimeInterval(answer.expires_in))
    }

    // MARK: - Events

    func send(_ event: TrackingEvent, _ title: TrackedTitle, token: String) async throws {
        guard let request = request(event, title, token: token) else { return }
        let (data, status) = try await send(request)
        switch status {
        case 200..<300:
            if Self.isUnknown(data) { throw TrackingError.unknownTitle }
        // Trakt: this was scrobbled a moment ago (409), or stopped under 1% (422).
        case 409, 422: return
        case 401: throw TrackingError.signedOut
        case 404: throw TrackingError.unknownTitle
        default: throw TrackingError.server(status)
        }
    }

    /// Nil when the service has no such thing: a like on Simkl.
    func request(_ event: TrackingEvent, _ title: TrackedTitle, token: String) -> URLRequest? {
        let whole = title.whole
        let list = title.kind == .movie ? "movies" : "shows"
        switch event {
        case .started(let progress): return apiRequest("/scrobble/start", scrobble(title, progress), token)
        case .paused(let progress): return apiRequest("/scrobble/pause", scrobble(title, progress), token)
        case .stopped(let progress): return apiRequest("/scrobble/stop", scrobble(title, progress), token)
        case .watched(let date): return apiRequest("/sync/history", watched(title, at: date), token)
        case .rated(let score):
            return apiRequest("/sync/ratings", [list: [media(whole, adding: ["rating": min(max(score, 1), 10)])]], token)
        case .unrated: return apiRequest("/sync/ratings/remove", [list: [media(whole)]], token)
        case .liked(let liked):
            guard service.hasLikes else { return nil }
            return apiRequest(liked ? "/sync/favorites" : "/sync/favorites/remove", [list: [media(whole)]], token)
        }
    }

    private func scrobble(_ title: TrackedTitle, _ progress: Double) -> [String: Any] {
        var body: [String: Any] = ["progress": (min(max(progress, 0), 100) * 100).rounded() / 100]
        body[title.kind.rawValue] = media(title.whole)
        if let episode = title.episode {
            var entry: [String: Any] = ["season": episode.season, "number": episode.number]
            if let ids = Self.json(episode.ids) { entry["ids"] = ids }
            body["episode"] = entry
        }
        return body
    }

    private func watched(_ title: TrackedTitle, at date: Date) -> [String: Any] {
        let when = date.formatted(.iso8601)
        guard let episode = title.episode else { return ["movies": [media(title, adding: ["watched_at": when])]] }
        // Trakt names an episode by its own id alone, which is all there is when the show's is missing.
        if service == .trakt, title.ids.isEmpty, let ids = Self.json(episode.ids) {
            return ["episodes": [["ids": ids, "watched_at": when]]]
        }
        let entry: [String: Any] = ["number": episode.number, "watched_at": when]
        return ["shows": [media(title, adding: ["seasons": [["number": episode.season, "episodes": [entry]]]])]]
    }

    private func media(_ title: TrackedTitle, adding extra: [String: Any] = [:]) -> [String: Any] {
        var entry = extra
        entry["title"] = title.title
        if let year = title.year { entry["year"] = year }
        if let ids = Self.json(title.ids) { entry["ids"] = ids }
        return entry
    }

    private static func json(_ ids: TrackedTitle.IDs) -> [String: Any]? {
        guard !ids.isEmpty else { return nil }
        var json: [String: Any] = [:]
        json["imdb"] = ids.imdb
        json["tmdb"] = ids.tmdb
        json["tvdb"] = ids.tvdb
        return json
    }

    /// Both services answer 2xx for a title they couldn't match, and list it in `not_found`.
    private static func isUnknown(_ data: Data) -> Bool {
        guard let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let missing = body["not_found"] as? [String: Any] else { return false }
        return missing.values.contains { ($0 as? [Any])?.isEmpty == false }
    }

    // MARK: - Transport

    private func apiRequest(_ path: String, _ body: [String: Any], _ token: String) -> URLRequest {
        var url = URL(string: (service == .trakt ? "https://api.trakt.tv" : "https://api.simkl.com") + path)!
        if service == .simkl {
            url.append(queryItems: [URLQueryItem(name: "client_id", value: clientID), URLQueryItem(name: "app-name", value: "rivulet"),
                                    URLQueryItem(name: "app-version", value: Self.version)])
        }
        var request = post(url, try? JSONSerialization.data(withJSONObject: body, options: .sortedKeys), type: "application/json")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if service == .trakt {
            request.setValue("2", forHTTPHeaderField: "trakt-api-version")
            request.setValue(clientID, forHTTPHeaderField: "trakt-api-key")
        }
        return request
    }

    private func authRequest(_ path: String, _ fields: [String: String?]) -> URLRequest {
        let fields = fields.compactMapValues { $0 }
        switch service {
        case .trakt:
            return post(URL(string: "https://auth.trakt.tv" + path)!, try? JSONEncoder().encode(fields), type: "application/json")
        case .simkl:
            let form = fields.sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" }
                .joined(separator: "&")
            return post(URL(string: "https://api.simkl.com" + path)!, Data(form.utf8), type: "application/x-www-form-urlencoded")
        }
    }

    private func post(_ url: URL, _ body: Data?, type: String) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue(type, forHTTPHeaderField: "Content-Type")
        request.setValue("Rivulet/\(Self.version)", forHTTPHeaderField: "User-Agent")
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await transport(request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            if isCancellationError(error) { throw CancellationError() }
            throw TrackingError.unreachable
        }
    }

    private struct Failure: Decodable {
        let error: String
        let error_description: String?

        init?(_ data: Data) {
            guard let failure = try? JSONDecoder().decode(Failure.self, from: data) else { return nil }
            self = failure
        }
    }

    /// Why a sign-in failed. Only the service's code is passed on: its longer text could repeat the client ID.
    private static func refusal(_ data: Data, _ status: Int) -> TrackingError {
        guard status < 500, let failure = Failure(data) else { return .server(status) }
        guard failure.error == "invalid_client" else { return .refused(status, String(failure.error.prefix(60))) }
        // Simkl gives both cases the same code, and tells them apart in the text alone.
        return failure.error_description?.contains("not enabled for OAuth 2.0") == true ? .oldClientID : .wrongClientID
    }
}
