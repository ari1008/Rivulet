// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Where the libraries' titles stream in one country. TMDB answers for one title at a time, with
/// JustWatch's data, so the answers are kept on disk and only the missing and old ones are asked.
@MainActor
final class StreamingGuide {
    /// A title as TMDB numbers it.
    nonisolated struct Title: Hashable, Sendable {
        let type: TMDBMediaType
        let id: Int

        init(type: TMDBMediaType, id: Int) {
            self.type = type
            self.id = id
        }

        /// Nil without a TMDB id from the server.
        init?(_ item: MediaItem) {
            guard let id = item.externalIDs?["tmdb"].flatMap(Int.init) else { return nil }
            switch item.kind {
            case .movie: self.init(type: .movie, id: id)
            case .show: self.init(type: .tv, id: id)
            default: return nil
            }
        }

        var key: String { "\(type.rawValue)/\(id)" }
    }

    private nonisolated struct Answer: Codable, Sendable {
        let platforms: Set<StreamingPlatform>
        let fetchedAt: Date
    }

    typealias Fetch = @Sendable (Title) async throws -> Set<StreamingPlatform>

    /// Services drop and add titles every month; a week late is close enough.
    private static let maxAge: TimeInterval = 7 * 24 * 3600
    /// Asked at once, under TMDB's limit of about 40 requests a second.
    private nonisolated static let concurrentRequests = 4
    /// Titles asked before looking at how many failed.
    private static let batchSize = 100
    /// Between two saves: each one is written whole, and sorts the collections again.
    private static let saveInterval: Duration = .seconds(10)

    private let file: URL
    private let fetch: Fetch
    /// False while the app has no TMDB key: nothing is asked, and nothing already known shows.
    private let available: () -> Bool
    private var answers: [String: Answer]?
    private var updating: Task<Void, Never>?

    init(file: URL, available: @escaping () -> Bool = { true }, fetch: @escaping Fetch) {
        self.file = file
        self.available = available
        self.fetch = fetch
    }

    var isAvailable: Bool { available() }

    /// The guide for the device's region, available with a TMDB key, typed or built in: the App
    /// Store's proxy does not serve this route.
    static func local() -> StreamingGuide? {
        guard let region = Locale.current.region?.identifier else { return nil }
        let session = TMDBTransport.makeSession()
        return StreamingGuide(file: .cachesDirectory.appending(path: "StreamingGuide-\(region).json"),
                              available: { TMDBCredential.current != nil }) { title in
            let data = try await TMDBTransport.data("tmdb/watch_providers/\(title.id)",
                                                    query: [URLQueryItem(name: "type", value: title.type.rawValue)], session: session)
            return try platforms(in: data, region: region)
        }
    }

    /// The services each known title streams on, by `Title.key`; an empty set streams nowhere.
    func platforms() async -> [String: Set<StreamingPlatform>] {
        guard isAvailable else { return [:] }
        return await load().mapValues(\.platforms)
    }

    /// Asks for the titles not known yet, then the old ones, in the order given. `onChange` runs as answers land. One
    /// update runs at a time: a call during another is dropped.
    func update(_ titles: [Title], onChange: @escaping () -> Void) {
        guard isAvailable, updating == nil else { return }
        updating = Task {
            await fetchMissing(titles, onChange: onChange)
            updating = nil
        }
    }

    func waitForUpdate() async { await updating?.value }

    private func fetchMissing(_ titles: [Title], onChange: () -> Void) async {
        var known = await load()
        var seen = Set<Title>()
        let unique = titles.filter { seen.insert($0).inserted }
        let old = unique.filter { title in known[title.key].map { Date.now.timeIntervalSince($0.fetchedAt) > Self.maxAge } ?? false }
        let wanted = unique.filter { known[$0.key] == nil } + old
        var savedAt: ContinuousClock.Instant?
        var unsaved = false
        func save() {
            guard unsaved else { return }
            answers = known
            try? JSONEncoder().encode(known).write(to: file, options: .atomic)
            onChange()
            savedAt = .now
            unsaved = false
        }
        defer { save() }
        for start in stride(from: 0, to: wanted.count, by: Self.batchSize) {
            let batch = Array(wanted[start..<min(start + Self.batchSize, wanted.count)])
            let found = await Self.fetchAll(batch, fetch)
            if !found.isEmpty {
                known.merge(found.map { ($0.key.key, Answer(platforms: $0.value, fetchedAt: .now)) }) { $1 }
                unsaved = true
                if savedAt.map({ ContinuousClock.now - $0 >= Self.saveInterval }) ?? true { save() }
            }
            // Offline, a refused key or too many requests: the rest waits for the next update.
            if found.count * 2 < batch.count { return }
        }
    }

    /// Only the titles that got an answer.
    private nonisolated static func fetchAll(_ titles: [Title], _ fetch: @escaping Fetch) async -> [Title: Set<StreamingPlatform>] {
        await withTaskGroup(of: (Title, Set<StreamingPlatform>?).self) { group in
            var waiting = titles.makeIterator()
            func addNext() {
                guard let title = waiting.next() else { return }
                group.addTask { (title, try? await fetch(title)) }
            }
            for _ in 0..<concurrentRequests { addNext() }
            var found: [Title: Set<StreamingPlatform>] = [:]
            for await (title, platforms) in group {
                found[title] = platforms
                addNext()
            }
            return found
        }
    }

    private func load() async -> [String: Answer] {
        if let answers { return answers }
        let file = file
        let stored = await Task.detached {
            (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Answer].self, from: $0) } ?? [:]
        }.value
        if answers == nil { answers = stored }
        return answers ?? stored
    }

    /// TMDB's `watch/providers` reply: the services that include the title in `region`, with a
    /// subscription or with ads. Renting and buying do not count.
    nonisolated static func platforms(in data: Data, region: String) throws -> Set<StreamingPlatform> {
        struct Reply: Decodable {
            struct Offers: Decodable {
                let flatrate: [Provider]?
                let ads: [Provider]?
            }
            struct Provider: Decodable {
                let name: String
                enum CodingKeys: String, CodingKey { case name = "provider_name" }
            }
            let results: [String: Offers]
        }
        let offers = try JSONDecoder().decode(Reply.self, from: data).results[region]
        let names = ((offers?.flatrate ?? []) + (offers?.ads ?? [])).map(\.name)
        return Set(StreamingPlatform.allCases.filter { platform in names.contains(where: platform.isProvider) })
    }
}
