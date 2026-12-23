// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import Foundation

/// One title's search over every online source: finds, ranks, and hands the player the one picked.
/// A source that fails or is slow is named in `problems` and never holds back the others.
@MainActor
final class OnlineSubtitleFinder: ObservableObject {
    enum Phase: Equatable { case idle, searching, done }

    enum Outcome: Equatable {
        case installed(RankedSubtitle)
        /// Nothing left to try in the preferred language.
        case nothingLeft
        case failed(SubtitleSourceError)
    }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var results: [RankedSubtitle] = []
    @Published private(set) var problems: [SubtitleSourceKind: SubtitleSourceError] = [:]
    /// The row being downloaded.
    @Published private(set) var downloading: RankedSubtitle.ID?
    /// The last one turned on.
    @Published private(set) var installed: RankedSubtitle.ID?
    /// ISO 639-1, the one the person reads first.
    @Published private(set) var languages: [String]
    /// False without any source for this title: no account yet, and a movie.
    @Published private(set) var hasSources = true

    typealias Install = (SubtitleFile, OnlineSubtitle, _ name: String) async -> Bool

    private let makeQuery: ([String]) async -> SubtitleQuery?
    private let sources: () -> [any SubtitleSource]
    private let install: Install
    private let timeout: Duration
    private var query: SubtitleQuery?
    private var searchedKinds: Set<SubtitleSourceKind> = []
    /// Given to the person already, or impossible to open: "next" moves past them.
    private var tried: Set<RankedSubtitle.ID> = []
    private var search: Task<Void, Never>?

    init(languages: [String], timeout: Duration = .seconds(15), sources: @escaping () -> [any SubtitleSource],
         query: @escaping ([String]) async -> SubtitleQuery?, install: @escaping Install) {
        self.languages = languages
        self.timeout = timeout
        self.sources = sources
        makeQuery = query
        self.install = install
    }

    /// Searches unless it is done already with the same accounts.
    func start() async {
        if phase == .done, Set(usable(sources()).map(\.kind)) == searchedKinds { return }
        if let search, phase == .searching { return await search.value }
        let task = Task { await run() }
        search = task
        await task.value
    }

    /// Asks every source again, for one that was down.
    func retry() async {
        guard phase == .done else { return }
        phase = .idle
        await start()
    }

    /// Puts `language` first and searches again.
    func change(to language: String) async {
        guard language != languages.first else { return }
        languages = [language] + languages.filter { $0 != language }.suffix(1)
        search?.cancel()
        query?.languages = languages
        phase = .idle
        await start()
    }

    /// Turns on the best one, searching first when needed. Called again, the next best.
    func takeNext() async -> Outcome {
        await start()
        var failure: SubtitleSourceError?
        // A few in a row can be broken; more than that is the services' trouble, not the files'.
        for _ in 0..<4 {
            guard let language = languages.first,
                  let next = SubtitleRanking.best(of: results, language: language, except: tried) else { break }
            switch await take(next) {
            case .failed(let error): failure = error
            case let outcome: return outcome
            }
        }
        if let failure { return .failed(failure) }
        if results.isEmpty, let problem = problems.values.first { return .failed(problem) }
        return .nothingLeft
    }

    /// Downloads one, from another source when its own refuses, and turns it on.
    func take(_ item: RankedSubtitle) async -> Outcome {
        downloading = item.id
        defer { downloading = nil }
        let sources = sources()
        var failure = SubtitleSourceError.unreadable
        for copy in item.copies {
            guard let source = sources.first(where: { $0.kind == copy.source }) else { continue }
            do {
                let data = try await source.download(copy)
                let file = try SubtitleFile.read([(name: item.release ?? "", data: data)], language: copy.language, for: query)
                guard await install(file, copy, item.release ?? copy.source.name) else { return .failed(.unreadable) }
                tried.insert(item.id)
                installed = item.id
                return .installed(item)
            } catch {
                failure = error as? SubtitleSourceError ?? .unreadable
            }
        }
        tried.insert(item.id)
        return .failed(failure)
    }

    // MARK: - Searching

    /// Subvault has shows only.
    private func usable(_ sources: [any SubtitleSource]) -> [any SubtitleSource] {
        guard let query, query.episode == nil else { return sources }
        return sources.filter { $0.kind != .subvault }
    }

    private func run() async {
        phase = .searching
        if query == nil { query = await makeQuery(languages) }
        guard !Task.isCancelled else { return }
        let sources = usable(sources())
        hasSources = !sources.isEmpty && query != nil
        searchedKinds = Set(sources.map(\.kind))
        guard let query, hasSources else {
            results = []
            problems = [:]
            phase = .done
            return
        }
        let timeout = timeout
        let answers = await withTaskGroup(of: (SubtitleSourceKind, Result<[OnlineSubtitle], SubtitleSourceError>).self) { group in
            for source in sources {
                group.addTask { (source.kind, await Self.search(source, query, timeout)) }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        guard !Task.isCancelled else { return }
        var found: [OnlineSubtitle] = []
        problems = [:]
        for (kind, answer) in answers {
            switch answer {
            case .success(let subtitles): found += subtitles
            case .failure(let error): problems[kind] = error
            }
        }
        results = SubtitleRanking.rank(found, for: query)
        phase = .done
    }

    private nonisolated static func search(_ source: any SubtitleSource, _ query: SubtitleQuery,
                                           _ timeout: Duration) async -> Result<[OnlineSubtitle], SubtitleSourceError> {
        await withTaskGroup(of: Result<[OnlineSubtitle], SubtitleSourceError>.self) { group in
            group.addTask {
                do { return .success(try await source.search(query)) } catch {
                    return .failure(error as? SubtitleSourceError ?? .unreachable)
                }
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return .failure(.unreachable)
            }
            let first = await group.next() ?? .failure(.unreachable)
            group.cancelAll()
            return first
        }
    }
}
