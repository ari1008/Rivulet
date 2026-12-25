// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import Foundation

/// The people at home. Each has their own teams, favorite channels, lists, hidden scores, languages and tracking
/// accounts. What was watched belongs to the media servers' own users: a person can have theirs (`Viewer.serverUsers`),
/// which `enter` switches to.
@MainActor
final class ViewerStore: ObservableObject {
    static let shared = ViewerStore()
    nonisolated static let storageKey = "viewers"

    nonisolated struct Saved: SyncMergeable {
        var viewers: [Viewer] = []

        func joined(with other: Self) -> Self {
            let known = Set(viewers.map(\.id))
            return Saved(viewers: viewers + other.viewers.filter { !known.contains($0.id) })
        }
    }

    /// Empty until a second person is added; then the first person leads.
    @Published private(set) var viewers: [Viewer]
    @Published private(set) var activeID: String

    private let defaults: UserDefaults
    /// Makes every store read the new person's settings. Tests pass their own.
    private let switched: @MainActor (_ suffix: String?) -> Void
    private let forget: @MainActor (_ suffix: String) -> Void
    private let servers: ViewerServers
    /// Wrong codes, by person.
    private var tries: [String: CodeTries] = [:]

    init(defaults: UserDefaults = .standard, switched: @escaping @MainActor (String?) -> Void = ViewerStore.reloadStores,
         forget: @escaping @MainActor (String) -> Void = TrackingHub.forget, servers: ViewerServers = .signedIn) {
        self.defaults = defaults
        self.switched = switched
        self.forget = forget
        self.servers = servers
        viewers = Self.load(defaults)
        activeID = defaults.string(forKey: ViewerKeys.activeKey) ?? Viewer.firstID
    }

    var active: Viewer? { viewers.first { $0.id == activeID } }
    var isShared: Bool { viewers.count > 1 }
    var first: Viewer? { viewers.first(where: \.isFirst) }
    /// Whether the person here sets up the servers, the sources and the other people.
    var isManager: Bool { activeID == Viewer.firstID }

    private static func load(_ defaults: UserDefaults) -> [Viewer] {
        SyncMerge.decode(Saved.self, defaults.data(forKey: storageKey))?.viewers ?? []
    }

    private func save(_ viewers: [Viewer]) {
        self.viewers = viewers
        defaults.set(SyncMerge.encode(Saved(viewers: viewers)), forKey: Self.storageKey)
    }

    // MARK: People

    /// Nil when the name is blank. The person already here becomes the first one, with all they had.
    @discardableResult
    func add(_ name: String) -> Viewer? {
        guard let name = Self.cleaned(name) else { return nil }
        let viewer = Viewer(id: String(UUID().uuidString.prefix(8)), name: name)
        let before = viewers.isEmpty ? [Viewer(id: Viewer.firstID, name: String(localized: "Me"))] : viewers
        save(before + [viewer])
        return viewer
    }

    func rename(_ id: String, to name: String) {
        guard let name = Self.cleaned(name) else { return }
        change(id) { $0.name = name }
    }

    func setPhoto(_ photo: Data?, of id: String) { change(id) { $0.photo = photo } }

    /// Nil takes the code away.
    func setCode(_ digits: String?, of id: String) {
        guard let digits else { return change(id) { $0.code = nil } }
        guard let code = ViewerCode(digits) else { return }
        change(id) { $0.code = code }
    }

    /// Gives a person their own user on a server; nil shares the first person's.
    func setServerUser(_ userID: String?, on kind: MediaProviderKind, of id: String) {
        // From now on the user in place says who is here, so the first person keeps the one they have.
        if isManager, let current = servers.activeUser(kind) {
            change(Viewer.firstID) { $0.serverUsers = ($0.serverUsers ?? [:]).merging([kind.rawValue: current]) { $1 } }
        }
        change(id) {
            var users = $0.serverUsers ?? [:]
            users[kind.rawValue] = userID
            $0.serverUsers = users.isEmpty ? nil : users
        }
    }

    /// The person here picked another user in a server's own page: that user is theirs from now on.
    func serverUserChosen(_ userID: String, on kind: MediaProviderKind) {
        guard active?.serverUsers?[kind.rawValue] != nil else { return }
        change(activeID) { $0.serverUsers?[kind.rawValue] = userID }
    }

    private func change(_ id: String, _ edit: (inout Viewer) -> Void) {
        guard let index = viewers.firstIndex(where: { $0.id == id }) else { return }
        var changed = viewers
        edit(&changed[index])
        if changed != viewers { save(changed) }
    }

    /// Removes a person and all they had. The first person stays.
    func delete(_ viewer: Viewer) {
        guard let suffix = viewer.suffix else { return }
        if activeID == viewer.id { use(Viewer.firstID) }
        save(viewers.filter { $0.id != viewer.id })
        for base in ViewerKeys.personal { defaults.removeObject(forKey: ViewerKeys.key(base, viewer: suffix)) }
        forget(suffix)
    }

    // MARK: Entering

    enum Entry: Equatable {
        case entered
        /// The code did not do it.
        case refused(LockCode.Attempt)
        /// Their server user could not be reached; nothing changed.
        case failed(String)
    }

    /// Whose code has to be typed to enter `viewer`'s profile.
    func codeHolder(for viewer: Viewer) -> Viewer? { viewer.code == nil ? nil : viewer }

    /// The server account that can replace the first person's forgotten code. Nobody else could give them a new one.
    var recoveryAccount: (kind: MediaProviderKind, userName: String)? {
        guard let first, first.code != nil, let account = servers.account(of: first) else { return nil }
        return (account.server.kind, account.name)
    }

    /// Takes the first person's code away once their server accepts the password. Throws what the server says.
    func forgetFirstCode(password: String) async throws {
        guard let first, let account = servers.account(of: first), !password.isEmpty else { throw MediaProviderError.unauthorized }
        try await account.server.checkPassword(account.name, password)
        setCode(nil, of: first.id)
        tries[first.id] = nil
    }

    /// Checks the code, switches each server to the person's user, then the app to the person.
    func enter(_ viewer: Viewer, code typed: String? = nil, now: Date = Date()) async -> Entry {
        if let holder = codeHolder(for: viewer), let code = holder.code {
            let attempt = tries[holder.id, default: CodeTries()].attempt(now: now) { typed.map(code.matches) ?? false }
            guard attempt == .opened else { return .refused(attempt) }
        }
        if let problem = await servers.follow(viewer, first: first) { return .failed(problem) }
        use(viewer.id)
        return .entered
    }

    func use(_ id: String) {
        guard id != activeID, id == Viewer.firstID || viewers.contains(where: { $0.id == id }) else { return }
        let suffix = id == Viewer.firstID ? nil : id
        if let suffix { defaults.set(suffix, forKey: ViewerKeys.activeKey) } else { defaults.removeObject(forKey: ViewerKeys.activeKey) }
        activeID = id
        switched(suffix)
    }

    /// iCloud changed the people under us. Someone deleted elsewhere is no longer using this device.
    func reload() {
        viewers = Self.load(defaults)
        if active == nil { use(Viewer.firstID) }
    }

    private static func cleaned(_ name: String) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : String(name.prefix(30))
    }

    static func reloadStores(_ suffix: String?) {
        SportFollowStore.shared.reload()
        ChannelListStore.shared.reload()
        ScoreGuard.shared.reload()
        LiveTVDataStore.shared.loadPersonal()
        TrackingHub.use(viewer: suffix)
    }
}
