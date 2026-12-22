// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Fixtures, results and tables of the competitions one source covers.
nonisolated protocol SportsFeed: Sendable {
    /// Events starting inside `span`. A source may return more around it.
    func events(in competition: Competition, during span: DateInterval) async throws -> [SportEvent]
    func teams(in competition: Competition) async throws -> [SportTeam]
    /// A team's results and coming matches, in any competition the source knows.
    func schedule(of team: SportTeam, in competition: Competition) async throws -> [SportEvent]
    func standings(in competition: Competition) async throws -> [StandingsTable]
    func recap(of event: SportEvent, in competition: Competition) async throws -> EventRecap
}

extension SportsFeed {
    func schedule(of team: SportTeam, in competition: Competition) async throws -> [SportEvent] {
        let day: TimeInterval = 86_400
        let span = DateInterval(start: Date(timeIntervalSinceNow: -45 * day), end: Date(timeIntervalSinceNow: 60 * day))
        return try await events(in: competition, during: span).filter { $0.involves(team.id) }
    }

    /// The teams of the fixtures known around today.
    func teams(in competition: Competition) async throws -> [SportTeam] {
        let day: TimeInterval = 86_400
        let span = DateInterval(start: Date(timeIntervalSinceNow: -30 * day), end: Date(timeIntervalSinceNow: 30 * day))
        let sides = try await events(in: competition, during: span).filter { !$0.isRace }.flatMap(\.sides)
        return Set(sides.map(\.team)).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func standings(in competition: Competition) async throws -> [StandingsTable] { [] }
    func recap(of event: SportEvent, in competition: Competition) async throws -> EventRecap { EventRecap() }
}

nonisolated enum SportsFeedError: Error { case badResponse(Int), notCovered }

/// Fetches JSON, sharing one request between callers and keeping each answer for a while.
actor SportsHTTP {
    static let shared = SportsHTTP()

    private struct Entry { let data: Data; let expires: Date }
    private var cache: [URL: Entry] = [:]
    private var running: [URL: Task<Data, Error>] = [:]
    private var nextTurn: [String: Date] = [:]
    private let reusesOldAnswers: Bool
    private let load: @Sendable (URL) async throws -> (Data, URLResponse)

    /// `reusesOldAnswers`: when a source stops answering, its last answer beats an error page. Not where a score's age is told.
    init(reusesOldAnswers: Bool = true,
         load: @escaping @Sendable (URL) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(from: $0) }) {
        self.reusesOldAnswers = reusesOldAnswers
        self.load = load
    }

    /// `spacing` is the least time between two requests to the host, for sources that ration them.
    func json<T: Decodable & Sendable>(_ type: T.Type, from url: URL, maxAge: TimeInterval, spacing: TimeInterval = 0) async throws -> T {
        let data = try await data(from: url, maxAge: maxAge, spacing: spacing)
        return try await Task.detached { try JSONDecoder().decode(T.self, from: data) }.value
    }

    private func data(from url: URL, maxAge: TimeInterval, spacing: TimeInterval) async throws -> Data {
        if let entry = cache[url], entry.expires > Date() { return entry.data }
        if let task = running[url] { return try await task.value }
        let wait = reserveTurn(host: url.host() ?? "", spacing: spacing)
        let task = Task { [load] in
            if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
            let (data, response) = try await load(url)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            guard status == 200 else { throw SportsFeedError.badResponse(status) }
            return data
        }
        running[url] = task
        defer { running[url] = nil }
        do {
            let data = try await task.value
            cache = cache.filter { $0.value.expires > Date() }
            cache[url] = Entry(data: data, expires: Date(timeIntervalSinceNow: maxAge))
            return data
        } catch {
            if reusesOldAnswers, let entry = cache[url] { return entry.data }
            throw error
        }
    }

    private func reserveTurn(host: String, spacing: TimeInterval) -> TimeInterval {
        guard spacing > 0 else { return 0 }
        let turn = max(nextTurn[host] ?? .distantPast, Date())
        nextTurn[host] = turn.addingTimeInterval(spacing)
        return turn.timeIntervalSinceNow
    }
}
