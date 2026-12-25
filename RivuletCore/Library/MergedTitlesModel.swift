// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import CryptoKit
import Foundation

/// A grid of several libraries' titles: the first ones, then more as the viewer scrolls. What the device kept shows at
/// once, and the servers' answers take its place where it stands. No library waits for another, and no wait is endless.
@MainActor
final class MergedTitlesModel: ObservableObject {
    /// What to list, and for whom.
    struct Request: Equatable {
        let libraries: [MediaLibrary]
        let sort: LibrarySortOption
        /// The accounts and the person: a list is never shown to another.
        var owner = ""
        /// What the adult lock hides.
        var shield = 0
        /// Another value means the same titles, one of them marked since.
        var revision = 0

        fileprivate func isSamePlace(as other: Request) -> Bool {
            sort == other.sort && owner == other.owner && shield == other.shield
        }

        /// By id: a library read again from its server can differ in its name or its settings.
        fileprivate var ids: [String] { libraries.map(\.listKey) }
    }

    enum State: Equatable {
        case loading, titles, empty
        /// Why there is nothing to show.
        case failed(String)
    }

    typealias Load = @Sendable (Page) async throws -> PagedResult<MediaItem>
    /// The titles the device has of a library, in the list's order.
    typealias Kept = @MainActor (MediaLibrary) async -> [MediaItem]?

    private struct Library {
        let library: MediaLibrary
        let load: Load?
        var listing = MergedTitles.Listing()
        var asked: Task<Void, Never>?
        /// It takes longer than anyone waits: the list goes on without it, and takes it back when it answers.
        var isLate = false
        var failure: String?

        mutating func take(_ answer: Result<PagedResult<MediaItem>, any Error>) {
            asked = nil
            isLate = false
            switch answer {
            case .success(let page):
                listing.confirmed += page.items.map { item in
                    var item = item
                    item.libraryID = library.id
                    return item
                }
                listing.isFinished = page.items.isEmpty || listing.confirmed.count >= page.total
            case .failure(let error):
                failure = isCancellationError(error) ? MediaProviderError.unreachable.localizedDescription : error.localizedDescription
            }
        }
    }

    @Published private(set) var titles: [MediaItem] = []
    @Published private(set) var state = State.loading

    private static let step = 60
    /// Beyond it the servers alone answer: a list of tens of thousands is not held twice.
    private static let keptLimit = 1000
    private let files: SealedFiles?
    private let patience: Duration
    private let deadline: Duration
    private var request: Request?
    private var libraries: [Library] = []
    private var limit = MergedTitlesModel.step
    private var askedAt = Date.distantPast
    private var savedTitles: [MediaItem] = []
    private weak var catalog: LibraryCatalog?
    private var kept: Kept?
    private var reading: Task<Void, Never>?

    /// `files` keeps the top of the list for the next launch.
    init(files: SealedFiles? = nil, patience: Duration = .seconds(15), deadline: Duration = .seconds(60)) {
        self.files = files
        self.patience = patience
        self.deadline = deadline
    }

    /// Shows the list, or leaves it as it is when it is the one shown and was read lately.
    func show(_ request: Request, catalog: LibraryCatalog, provider: @escaping (String) -> (any MediaProvider)?) {
        self.catalog = catalog
        show(request) { library in
            guard let provider = provider(library.providerID) else { return nil }
            return { page in try await provider.items(in: library, sort: request.sort.seamSort, page: page) }
        } kept: { [weak catalog] library in
            guard let provider = provider(library.providerID) else { return nil }
            return await catalog?.titles(in: library, of: provider, sort: request.sort, limit: Self.keptLimit)
        }
    }

    func show(_ request: Request, load: (MediaLibrary) -> Load?, kept: Kept? = nil) {
        let old = self.request
        self.request = request
        if let old, old.ids == request.ids, old.isSamePlace(as: request) {
            if old.revision != request.revision || isStale { askAgain() }
            return
        }
        // A library shown to the same person in the same order keeps what it has.
        let known = old?.isSamePlace(as: request) == true
            ? Dictionary(libraries.map { ($0.library.listKey, Self.kept($0.listing)) }, uniquingKeysWith: { first, _ in first }) : [:]
        libraries.forEach { $0.asked?.cancel() }
        libraries = request.libraries.map { Library(library: $0, load: load($0)) }
        self.kept = kept
        savedTitles = Self.fileName(request).flatMap { files?.read([MediaItem].self, $0) } ?? []
        if known.isEmpty { limit = Self.step }
        titles = []
        for index in libraries.indices {
            let library = libraries[index].library
            libraries[index].listing.kept = known[library.listKey]
                ?? savedTitles.filter { $0.ref.providerID == library.providerID && $0.libraryID == library.id }
        }
        askAgain()
    }

    /// Nothing of this list may be shown any more.
    func forget() {
        reading?.cancel()
        libraries.forEach { $0.asked?.cancel() }
        libraries = []
        request = nil
        titles = []
        state = .loading
    }

    /// Asks the servers for what is shown, and waits until they answered or are late.
    func refresh() async {
        askAgain()
        while !Task.isCancelled, libraries.contains(where: { $0.asked != nil && !$0.isLate }) { try? await Task.sleep(for: .milliseconds(50)) }
    }

    func loadMore() {
        guard titles.count >= limit else { return }
        limit += Self.step
        update()
    }

    // MARK: - The servers

    /// Read a while ago, or not all of it.
    private var isStale: Bool {
        Date.now.timeIntervalSince(askedAt) > 300 || libraries.contains { $0.failure != nil }
    }

    /// Everything shown stays, as titles the servers are to confirm.
    private func askAgain() {
        askedAt = .now
        for index in libraries.indices {
            libraries[index].asked?.cancel()
            libraries[index].asked = nil
            libraries[index].isLate = false
            libraries[index].failure = nil
            libraries[index].listing = MergedTitles.Listing(kept: Self.kept(libraries[index].listing))
        }
        update()
        readKept()
    }

    private nonisolated static func kept(_ listing: MergedTitles.Listing) -> [MediaItem] {
        let confirmed = Set(listing.confirmed.map(\.ref))
        return listing.confirmed + (listing.isFinished ? [] : listing.kept.filter { !confirmed.contains($0.ref) })
    }

    private func ask(_ index: Int) {
        let (key, page) = (libraries[index].library.listKey, Page(offset: libraries[index].listing.confirmed.count, limit: Self.step))
        guard let load = libraries[index].load else {
            libraries[index].failure = MediaProviderError.unreachable.localizedDescription
            return
        }
        let (patience, deadline, catalog) = (patience, deadline, catalog)
        libraries[index].asked = Task { [weak self] in
            catalog?.holdDownload()
            defer { catalog?.resumeDownload() }
            let late = Task { [weak self] in
                try await Task.sleep(for: patience)
                self?.change(key) { $0.isLate = true }
            }
            let answer = await WatchTogetherSession.within(deadline) { await Result { try await load(page) } }
            late.cancel()
            guard !Task.isCancelled else { return }
            self?.change(key) { $0.take(answer ?? .failure(MediaProviderError.unreachable)) }
        }
    }

    private func change(_ key: String, _ body: (inout Library) -> Void) {
        guard !Task.isCancelled, let index = libraries.firstIndex(where: { $0.library.listKey == key }) else { return }
        body(&libraries[index])
        update()
    }

    private func update() {
        guard let request else { return }
        let page = MergedTitles.page(libraries.map { library in
            var listing = library.listing
            listing.isAnswering = library.asked != nil && !library.isLate && !(listing.confirmed.isEmpty && listing.kept.isEmpty)
            return listing
        }, sort: request.sort, limit: limit)
        for index in page.unsure where libraries[index].asked == nil && libraries[index].failure == nil { ask(index) }
        let isShorter = page.titles.count < titles.count && libraries.contains { $0.asked != nil && !$0.isLate }
        let shown = isShorter ? MergedTitles.filled(page.titles, from: titles) : page.titles
        if titles != shown { titles = shown }
        let state = currentState
        if self.state != state { self.state = state }
        save()
    }

    private var currentState: State {
        if !titles.isEmpty { return .titles }
        if libraries.contains(where: { $0.asked != nil && !$0.isLate }) { return .loading }
        if let failure = libraries.lazy.compactMap(\.failure).first { return .failed(failure) }
        return libraries.contains(where: \.isLate) ? .failed(String(localized: "The server did not answer in time.")) : .empty
    }

    // MARK: - The device

    /// Goes on, after what is shown, with every title the device knows of.
    private func readKept() {
        reading?.cancel()
        guard let kept, let request else { return }
        reading = Task { [weak self] in
            for library in request.libraries {
                guard let titles = await kept(library) else { continue }
                self?.change(library.listKey) { $0.listing.keep(titles, sort: request.sort) }
            }
        }
    }

    /// Keeps the top of the list, once the servers agree with all of it.
    private func save() {
        guard let files, let request, let name = Self.fileName(request), !titles.isEmpty,
              libraries.allSatisfy({ $0.asked == nil && $0.failure == nil }) else { return }
        let top = Array(titles.prefix(Self.step))
        guard top != savedTitles else { return }
        savedTitles = top
        Task.detached(priority: .utility) { files.write(top, name) }
    }

    /// One file for each list, its name telling nothing. A subscription's films are on the device already, and some are locked.
    private static func fileName(_ request: Request) -> String? {
        guard !request.libraries.contains(where: { MediaProviderKind(providerID: $0.providerID) == .iptv }) else { return nil }
        let place = ([request.owner, request.sort.rawValue] + request.ids).joined(separator: "\n")
        return SHA256.hash(data: Data(place.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

private extension MediaLibrary {
    /// Its id is one server's own.
    nonisolated var listKey: String { "\(providerID)|\(id)" }
}
