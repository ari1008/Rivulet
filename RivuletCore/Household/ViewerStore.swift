// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import Foundation

/// One of the people sharing the app.
nonisolated struct Viewer: Codable, Hashable, Identifiable, Sendable {
    /// Short: iCloud limits the length of the keys it ends up in.
    let id: String
    var name: String

    static let firstID = "first"
    var isFirst: Bool { id == Self.firstID }
    /// What follows their keys.
    var suffix: String? { isFirst ? nil : id }
}

/// The people at home. Each has their own teams, favorite channels, lists, hidden scores and tracking accounts.
/// What was watched belongs to the media servers' own users, not to this.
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

    init(defaults: UserDefaults = .standard, switched: @escaping @MainActor (String?) -> Void = ViewerStore.reloadStores,
         forget: @escaping @MainActor (String) -> Void = TrackingHub.forget) {
        self.defaults = defaults
        self.switched = switched
        self.forget = forget
        viewers = Self.load(defaults)
        activeID = defaults.string(forKey: ViewerKeys.activeKey) ?? Viewer.firstID
    }

    var active: Viewer? { viewers.first { $0.id == activeID } }
    var isShared: Bool { viewers.count > 1 }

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
        guard let name = Self.cleaned(name), let index = viewers.firstIndex(where: { $0.id == id }) else { return }
        var changed = viewers
        changed[index].name = name
        save(changed)
    }

    /// Removes a person and all they had. The first person stays.
    func delete(_ viewer: Viewer) {
        guard let suffix = viewer.suffix else { return }
        if activeID == viewer.id { use(Viewer.firstID) }
        save(viewers.filter { $0.id != viewer.id })
        for base in ViewerKeys.personal { defaults.removeObject(forKey: ViewerKeys.key(base, viewer: suffix)) }
        forget(suffix)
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
        LiveTVDataStore.shared.loadFavorites()
        TrackingHub.use(viewer: suffix)
    }
}
