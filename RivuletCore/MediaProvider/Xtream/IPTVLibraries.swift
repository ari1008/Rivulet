// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import Foundation

/// The films and series of the Xtream subscriptions in use, and whether the app shows them. They have a
/// category of their own and never mix with the servers' Home or libraries; only a search asks both.
@MainActor
final class IPTVLibraries: ObservableObject {
    static let shared = IPTVLibraries()
    nonisolated static let shownKey = "showIPTVLibraries"

    enum Status: Equatable {
        case loading, failed
        case ready(films: Int, series: Int)
    }

    /// Movies and TV Shows of each subscription that has some; empty while hidden.
    @Published private(set) var libraries: [MediaLibrary] = []
    /// What reading each subscription gave, by provider id, for Settings.
    @Published private(set) var statuses: [String: Status] = [:]
    /// Whether some subscription in use could have films and series.
    @Published private(set) var hasSubscriptions = false
    @Published var isShown: Bool {
        didSet {
            guard isShown != oldValue else { return }
            if Self.savedSetting(defaults) != isShown { defaults.set(isShown, forKey: Self.shownKey) }
            follow()
        }
    }

    private(set) var providers: [XtreamMediaProvider] = []
    var isReading: Bool { statuses.values.contains(.loading) }

    /// "Movies", with its subscription's name once there are several.
    func title(of library: MediaLibrary) -> String {
        guard providers.count > 1, let provider = providers.first(where: { $0.id == library.providerID }) else { return library.title }
        return "\(library.title) · \(provider.displayName)"
    }

    private let defaults: UserDefaults
    private let registry: MediaProviderRegistry
    private let makeProvider: @MainActor (LiveTVDataStore.XtreamLogin) -> XtreamMediaProvider
    private var logins: [LiveTVDataStore.XtreamLogin] = []
    private var following = Set<AnyCancellable>()

    /// The two last parameters are for tests.
    init(defaults: UserDefaults = .standard, registry: MediaProviderRegistry = .shared,
         makeProvider: @escaping @MainActor (LiveTVDataStore.XtreamLogin) -> XtreamMediaProvider = IPTVLibraries.provider) {
        self.defaults = defaults
        self.registry = registry
        self.makeProvider = makeProvider
        isShown = Self.savedSetting(defaults)
    }

    /// Follows the Live TV sources, from launch on. Only an app with a page for them calls this.
    func start() {
        LiveTVDataStore.shared.$sources.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.use(LiveTVDataStore.shared.xtreamLogins) }
            .store(in: &following)
        // iCloud can bring the choice made on another device.
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reloadSetting() }
            .store(in: &following)
        // The adult lock can hide a whole library.
        AdultLock.shared.$shield.dropFirst().removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.recount() }
            .store(in: &following)
    }

    /// A child has no IPTV films, even with the same sources.
    func personChanged() {
        if !following.isEmpty { use(LiveTVDataStore.shared.xtreamLogins) }
    }

    private func reloadSetting() {
        let saved = Self.savedSetting(defaults)
        if saved != isShown { isShown = saved }
    }

    private static func savedSetting(_ defaults: UserDefaults) -> Bool { defaults.object(forKey: shownKey) as? Bool ?? true }

    func use(_ logins: [LiveTVDataStore.XtreamLogin]) {
        guard logins != self.logins else { return }
        self.logins = logins
        hasSubscriptions = !logins.isEmpty
        follow()
    }

    /// Hidden, nothing is registered and nothing is downloaded.
    private func follow() {
        providers = isShown ? logins.map(makeProvider) : []
        registry.setIPTVProviders(providers)
        libraries = libraries.filter { library in providers.contains { $0.id == library.providerID } }
        statuses = [:]
        for provider in providers { Task { await read(provider) } }
    }

    private func recount() {
        for provider in providers where statuses[provider.id] != .loading { Task { await read(provider, isQuiet: true) } }
    }

    private func read(_ provider: XtreamMediaProvider, isQuiet: Bool = false) async {
        if !isQuiet { statuses[provider.id] = .loading }
        let status: Status
        do {
            let summary = try await provider.summary()
            status = .ready(films: summary.films, series: summary.series)
            Task(priority: .utility) { await provider.catalog.rewriteOldFile() }
        } catch {
            status = .failed
        }
        // Hidden or replaced meanwhile.
        guard providers.contains(where: { $0 === provider }) else { return }
        statuses[provider.id] = status
        libraries = providers.flatMap { provider -> [MediaLibrary] in
            guard case .ready(let films, let series) = statuses[provider.id] else { return [] }
            return (films > 0 ? [provider.library(.films)] : []) + (series > 0 ? [provider.library(.series)] : [])
        }
    }

    /// Reads the lists again now, for a pull to refresh or a first reading that failed.
    func refresh() async {
        for provider in providers {
            try? await provider.catalog.refresh()
            await read(provider)
        }
    }

    static func providerID(ofSource id: String) -> String { "\(MediaProviderKind.iptv.rawValue):\(name(id))" }

    /// The part of a source's id that tells its login from another's.
    private static func name(_ sourceID: String) -> String { sourceID.split(separator: ":").last.map(String.init) ?? sourceID }

    private static func provider(_ login: LiveTVDataStore.XtreamLogin) -> XtreamMediaProvider {
        let name = name(login.id)
        let service = XtreamService(account: login.account)
        return XtreamMediaProvider(name: name, sourceName: login.name, service: service, catalog: XtreamCatalog(service: service, name: name, sourceID: login.id))
    }
}
