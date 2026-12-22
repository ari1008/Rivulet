// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import Observation

/// The connected tracking accounts, and the one way anything reaches them. An event a service couldn't take
/// (no connection, service down) is kept and sent again later; scrobble starts and pauses are not, being old news by then.
@Observable @MainActor
final class TrackingHub {
    /// The hub of the person using the app. Replaced on a switch, so what an earlier one still sends goes to its own accounts.
    private(set) static var shared = TrackingHub(viewer: UserDefaults.standard.string(forKey: ViewerKeys.activeKey))

    static func use(viewer: String?) { shared = TrackingHub(viewer: viewer) }

    /// Signs a deleted person out of every service, and removes what was kept about them.
    static func forget(viewer: String) {
        let hub = TrackingHub(viewer: viewer)
        hub.connected.forEach(hub.disconnect)
        try? FileManager.default.removeItem(at: hub.file)
    }

    /// `viewer` is nil for the first person.
    private convenience init(viewer: String?) {
        self.init(file: .applicationSupportDirectory.appending(path: viewer.map { "Tracking-\($0).json" } ?? "Tracking.json"),
                  secrets: .keychain(viewer: viewer))
    }

    /// What the person said about a title, kept here too: neither service is asked before showing it.
    struct Opinion: Codable, Equatable {
        /// Half stars, 1 to 10; nil for none.
        var score: Int?
        var liked = false
        var isEmpty: Bool { score == nil && !liked }
    }

    struct Pending: Codable, Equatable {
        let service: TrackingService
        let event: TrackingEvent
        let title: TrackedTitle
    }

    private struct Stored: Codable {
        /// The client ID each service is connected with.
        var clients: [TrackingService: String] = [:]
        /// By `TrackedTitle.key`.
        var opinions: [String: Opinion] = [:]
        var pending: [Pending] = []
        var watched: [WatchedMovie] = []
        /// Services whose sign-in ran out.
        var expired: Set<TrackingService> = []
        /// Nil until the person chooses.
        var asksForRating: Bool?
    }

    private static let maxPending = 500

    private var stored: Stored
    private let file: URL
    private let transport: TrackingClient.Transport?
    private let secrets: TrackingSecrets
    @ObservationIgnored private var refreshing: [TrackingService: Task<TrackingTokens, Error>] = [:]
    /// Events go out one at a time per service: a stop must not overtake its start.
    @ObservationIgnored private var tails: [TrackingService: Task<Void, Never>] = [:]

    init(file: URL = .applicationSupportDirectory.appending(path: "Tracking.json"), secrets: TrackingSecrets = .keychain(viewer: nil),
         transport: TrackingClient.Transport? = nil) {
        self.file = file
        self.secrets = secrets
        self.transport = transport
        stored = (try? JSONDecoder().decode(Stored.self, from: Data(contentsOf: file))) ?? Stored()
    }

    // MARK: - Accounts

    var connected: [TrackingService] { TrackingService.allCases.filter { stored.clients[$0] != nil } }
    func isConnected(_ service: TrackingService) -> Bool { stored.clients[service] != nil }
    func needsSignIn(_ service: TrackingService) -> Bool { stored.expired.contains(service) }

    func client(_ service: TrackingService, id: String) -> TrackingClient {
        guard let transport else { return TrackingClient(service: service, clientID: id) }
        return TrackingClient(service: service, clientID: id, transport: transport)
    }

    /// Throws when the keychain won't keep the tokens: the account would be gone at the next launch.
    func connect(_ service: TrackingService, clientID: String, tokens: TrackingTokens) throws {
        guard secrets.save(tokens, service) else { throw TrackingError.signedOut }
        stored.clients[service] = clientID
        stored.expired.remove(service)
        save()
        retryPending()
    }

    func disconnect(_ service: TrackingService) {
        let client = stored.clients[service].map { self.client(service, id: $0) }
        let tokens = secrets.load(service)
        secrets.delete(service)
        stored.clients[service] = nil
        stored.expired.remove(service)
        stored.pending.removeAll { $0.service == service }
        save()
        if let client, let tokens { Task { await client.revoke(tokens) } }
    }

    // MARK: - Opinions

    func opinion(of title: TrackedTitle) -> Opinion { stored.opinions[title.key] ?? Opinion() }

    /// Saves it here, then sends what changed to every connected service.
    func setOpinion(_ opinion: Opinion, of title: TrackedTitle) {
        let title = title.whole
        let old = self.opinion(of: title)
        guard opinion != old else { return }
        stored.opinions[title.key] = opinion.isEmpty ? nil : opinion
        save()
        if opinion.score != old.score { send(opinion.score.map(TrackingEvent.rated) ?? .unrated, title) }
        if opinion.liked != old.liked { send(.liked(opinion.liked), title) }
    }

    /// Whether finishing a title asks for stars: only once there is somewhere to send them, unless chosen.
    var asksForRating: Bool {
        get { stored.asksForRating ?? !connected.isEmpty }
        set {
            stored.asksForRating = newValue
            save()
        }
    }

    /// The title to ask about once the player has closed.
    var toRate: TrackedTitle?

    /// A movie, or a show with no episode after this one, was finished.
    func finished(_ title: TrackedTitle) {
        guard asksForRating, opinion(of: title).isEmpty else { return }
        toRate = title.whole
    }

    // MARK: - History

    /// Movies finished in the app, for the Letterboxd file.
    var watchedMovies: [WatchedMovie] { stored.watched }

    func noteWatched(_ title: TrackedTitle, at date: Date = Date()) {
        guard title.kind == .movie else { return }
        // A replay of the credits is not a second viewing.
        if let last = stored.watched.last(where: { $0.title == title }), date.timeIntervalSince(last.date) < 3 * 3600 { return }
        stored.watched.append(WatchedMovie(title: title, date: date))
        save()
    }

    // MARK: - Sending

    func send(_ event: TrackingEvent, _ title: TrackedTitle) {
        guard title.isIdentified else { return }
        for service in connected {
            if case .liked = event, !service.hasLikes { continue }
            enqueue(Pending(service: service, event: event, title: title))
        }
    }

    /// Sends what an earlier attempt couldn't. Called when the app opens and once an account is connected.
    func retryPending() {
        let waiting = stored.pending
        stored.pending = []
        save()
        waiting.forEach(enqueue)
    }

    var pendingCount: Int { stored.pending.count }

    /// Returns once everything asked for so far has been tried.
    func flush() async {
        for tail in tails.values { await tail.value }
    }

    private func enqueue(_ item: Pending) {
        let previous = tails[item.service]
        tails[item.service] = Task { [weak self] in
            await previous?.value
            await self?.deliver(item)
        }
    }

    private func deliver(_ item: Pending) async {
        guard let clientID = stored.clients[item.service] else { return }
        let client = client(item.service, id: clientID)
        do {
            do {
                try await client.send(item.event, item.title, token: await token(item.service, client))
            } catch TrackingError.signedOut {
                try await client.send(item.event, item.title, token: await token(item.service, client, renewing: true))
            }
        } catch let error as TrackingError {
            if error == .signedOut, stored.clients[item.service] != nil { stored.expired.insert(item.service) }
            if error.isTemporary { keep(item) }
            save()
        } catch {}
    }

    private func keep(_ item: Pending) {
        let event: TrackingEvent
        switch item.event {
        case .started, .paused: return
        // Later there is no playback to stop, only something that was watched.
        case .stopped(let progress):
            guard progress >= 80 else { return }
            event = .watched(Date())
        default: event = item.event
        }
        guard stored.clients[item.service] != nil else { return }
        stored.pending.append(Pending(service: item.service, event: event, title: item.title))
        stored.pending = stored.pending.suffix(Self.maxPending)
    }

    private func token(_ service: TrackingService, _ client: TrackingClient, renewing: Bool = false) async throws -> String {
        guard let tokens = secrets.load(service) else { throw TrackingError.signedOut }
        guard renewing || tokens.needsRefresh(at: Date()) else { return tokens.access }
        // Trakt's refresh token works once, so two callers share one refresh.
        if let running = refreshing[service] { return try await running.value.access }
        let task = Task { try await client.refresh(tokens) }
        refreshing[service] = task
        defer { refreshing[service] = nil }
        let fresh = try await task.value
        guard stored.clients[service] != nil else { throw TrackingError.signedOut }
        _ = secrets.save(fresh, service)
        return fresh.access
    }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(stored).write(to: file, options: .atomic)
    }
}

nonisolated struct WatchedMovie: Codable, Equatable, Sendable {
    let title: TrackedTitle
    let date: Date
}

/// Where the tokens live: the keychain, or memory in tests.
nonisolated struct TrackingSecrets: Sendable {
    let load: @Sendable (TrackingService) -> TrackingTokens?
    let save: @Sendable (TrackingTokens, TrackingService) -> Bool
    let delete: @Sendable (TrackingService) -> Void

    static func keychain(viewer: String?) -> TrackingSecrets { TrackingSecrets(
        load: { KeychainHelper.get(key($0, viewer)).flatMap { try? JSONDecoder().decode(TrackingTokens.self, from: Data($0.utf8)) } },
        save: { tokens, service in
            guard let data = try? JSONEncoder().encode(tokens) else { return false }
            return KeychainHelper.set(String(decoding: data, as: UTF8.self), forKey: key(service, viewer))
        },
        delete: { KeychainHelper.delete(key($0, viewer)) }
    ) }

    private static func key(_ service: TrackingService, _ viewer: String?) -> String {
        "tracking.\(service.rawValue)" + (viewer.map { ".\($0)" } ?? "")
    }
}
