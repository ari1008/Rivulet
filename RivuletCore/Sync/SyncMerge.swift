// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Joins the collections a viewer builds on several devices, for when both sides changed since they last
/// agreed (or never did). Everything is kept: at worst something removed on one device comes back once.
nonisolated enum SyncMerge {
    /// Nil for a key whose newer value simply wins.
    static func merged(_ key: String, local: Any, cloud: Any) -> Any? {
        let key = ViewerKeys.base(of: key)
        switch key {
        case _ where SyncCatalog.channelListKeys.contains(key):
            guard let local = local as? [String], let cloud = cloud as? [String] else { return nil }
            return union(cloud, local).filter(SyncCatalog.isSyncableChannelId)
        case ChannelListStore.storageKey: return merged(ChannelListStore.Saved.self, local, cloud)
        case ChannelNameStore.storageKey: return merged(ChannelNameStore.Saved.self, local, cloud)
        case SportFollowStore.storageKey: return merged(SportFollowStore.Saved.self, local, cloud)
        case ViewerStore.storageKey: return merged(ViewerStore.Saved.self, local, cloud)
        default: return nil
        }
    }

    /// The first list in its own order, then what only the second has.
    static func union<Element: Hashable>(_ first: [Element], _ second: [Element]) -> [Element] {
        var seen = Set<Element>()
        return (first + second).filter { seen.insert($0).inserted }
    }

    static func decode<Value: Decodable>(_ type: Value.Type, _ value: Any?) -> Value? {
        (value as? Data).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    /// Sorted keys: equal values must give equal bytes, or two devices would answer each other forever.
    static func encode(_ value: some Encodable) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(value)
    }

    private static func merged<Value: SyncMergeable>(_ type: Value.Type, _ local: Any, _ cloud: Any) -> Data? {
        guard let local = decode(type, local), let cloud = decode(type, cloud) else { return nil }
        return encode(cloud.joined(with: local))
    }
}

nonisolated protocol SyncMergeable: Codable {
    /// Both, with this one's order and names first.
    func joined(with other: Self) -> Self
}
