// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import Foundation

/// A list of channels the viewer made, such as "Sport FR". Channels may come from any source.
nonisolated struct ChannelList: Hashable, Codable, Identifiable, Sendable {
    let id: String
    var name: String
    var channelIds: [String]
}

/// A list or a whole folder shown on the Live TV page, under the favorite channels.
nonisolated enum PinnedCollection: Hashable, Codable, Sendable {
    case list(id: String)
    case folder(ChannelFolder)
}

/// The viewer's channel lists, and the lists and folders pinned to the Live TV page.
/// Saved as one plain value under one key, so it can join iCloud sync like the favorites.
@MainActor
final class ChannelListStore: ObservableObject {
    static let shared = ChannelListStore()
    nonisolated static let storageKey = "liveTVChannelLists"

    nonisolated struct Saved: SyncMergeable {
        var lists: [ChannelList] = []
        var pins: [PinnedCollection] = []

        func joined(with other: Self) -> Self {
            let theirs = Dictionary(other.lists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let shared = lists.map { list in
                var list = list
                list.channelIds = SyncMerge.union(list.channelIds, theirs[list.id]?.channelIds ?? [])
                return list
            }
            let known = Set(lists.map(\.id))
            return Saved(lists: shared + other.lists.filter { !known.contains($0.id) }, pins: SyncMerge.union(pins, other.pins))
        }

        /// Only the channels and pinned folders `isIncluded` accepts, by channel or source id.
        func keeping(_ isIncluded: (String) -> Bool) -> Self {
            let kept = lists.map { ChannelList(id: $0.id, name: $0.name, channelIds: $0.channelIds.filter(isIncluded)) }
            return Saved(lists: kept, pins: pins.filter {
                if case .folder(let folder) = $0 { isIncluded(folder.sourceId) } else { true }
            })
        }
    }

    @Published private var saved: Saved {
        didSet {
            // Reading someone's settings must not send them to iCloud as a change.
            guard let data = SyncMerge.encode(saved), data != SyncMerge.encode(Self.load(defaults)) else { return }
            defaults.set(data, forKey: ViewerKeys.current(Self.storageKey, in: defaults))
        }
    }

    var lists: [ChannelList] { saved.lists }
    var pins: [PinnedCollection] { saved.pins }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        saved = Self.load(defaults)
    }

    private static func load(_ defaults: UserDefaults) -> Saved {
        SyncMerge.decode(Saved.self, defaults.data(forKey: ViewerKeys.current(storageKey, in: defaults))) ?? Saved()
    }

    /// Another person uses the app, or iCloud changed the lists under us.
    func reload() { saved = Self.load(defaults) }

    // MARK: Lists

    /// A new list goes straight to the Live TV page: that is what it was made for.
    /// Nil when the name is blank.
    @discardableResult
    func create(named name: String, with channelIds: [String] = []) -> ChannelList? {
        guard let name = Self.cleaned(name) else { return nil }
        let list = ChannelList(id: UUID().uuidString, name: name, channelIds: channelIds)
        saved = Saved(lists: lists + [list], pins: pins + [.list(id: list.id)])
        return list
    }

    func rename(_ id: String, to name: String) {
        guard let name = Self.cleaned(name) else { return }
        update(id) { $0.name = name }
    }

    func delete(_ id: String) {
        saved = Saved(lists: lists.filter { $0.id != id }, pins: pins.filter { $0 != .list(id: id) })
    }

    func list(_ id: String) -> ChannelList? { lists.first { $0.id == id } }

    func toggle(_ channelId: String, in id: String) {
        update(id) { list in
            if let index = list.channelIds.firstIndex(of: channelId) {
                list.channelIds.remove(at: index)
            } else {
                list.channelIds.append(channelId)
            }
        }
    }

    func holds(_ station: Station, in id: String) -> Bool {
        guard let members = list(id)?.channelIds else { return false }
        return station.copies.contains { members.contains($0.id) }
    }

    /// Adds a station by its best copy, and removes it whole, whichever copies the list holds.
    func toggle(_ station: Station, in id: String) {
        guard holds(station, in: id) else { return toggle(station.channel.id, in: id) }
        let copies = Set(station.copies.map(\.id))
        update(id) { $0.channelIds.removeAll(where: copies.contains) }
    }

    /// Reorders the channels a list shows. Channels missing from the lineup keep their place.
    func moveChannels(in id: String, shown: Set<String>, fromOffsets source: IndexSet, toOffset destination: Int) {
        update(id) {
            $0.channelIds = LiveTVDataStore.moving($0.channelIds, shown: shown, fromOffsets: source, toOffset: destination)
        }
    }

    private func update(_ id: String, _ change: (inout ChannelList) -> Void) {
        guard let index = lists.firstIndex(where: { $0.id == id }) else { return }
        var copy = saved
        change(&copy.lists[index])
        saved = copy
    }

    private static func cleaned(_ name: String) -> String? { LiveGroupOrder.trimmed(name) }

    // MARK: Pins

    func isPinned(_ collection: PinnedCollection) -> Bool { pins.contains(collection) }

    func togglePin(_ collection: PinnedCollection) {
        saved.pins = isPinned(collection) ? pins.filter { $0 != collection } : pins + [collection]
    }

    func movePin(_ collection: PinnedCollection, up: Bool) {
        guard let index = pins.firstIndex(of: collection) else { return }
        let target = up ? index - 1 : index + 1
        guard pins.indices.contains(target) else { return }
        saved.pins.swapAt(index, target)
    }
}
