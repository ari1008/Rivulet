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

    private nonisolated struct Saved: Codable {
        var lists: [ChannelList] = []
        var pins: [PinnedCollection] = []
    }

    @Published private var saved: Saved {
        didSet {
            guard let data = try? JSONEncoder().encode(saved) else { return }
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    var lists: [ChannelList] { saved.lists }
    var pins: [PinnedCollection] { saved.pins }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        saved = defaults.data(forKey: Self.storageKey).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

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
