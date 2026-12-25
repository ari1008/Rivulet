// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import Foundation

/// The viewer's `FolderChoice`. It belongs to this device and is not synced: an iPad may be short of memory where
/// an Apple TV is not.
@MainActor
final class FolderChoiceStore: ObservableObject {
    static let shared = FolderChoiceStore()
    nonisolated static let storageKey = "liveTVFolderChoice"

    /// The channels follow at the next reading (`LiveTVDataStore.readChosenFolders`).
    @Published var choice: FolderChoice {
        didSet {
            guard choice != oldValue, let data = try? JSONEncoder().encode(choice) else { return }
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    private let defaults: UserDefaults
    /// The channels planned to be recorded, and those just watched.
    private let inUse: @MainActor () -> Set<String>

    init(defaults: UserDefaults = .standard, inUse: @escaping @MainActor () -> Set<String> = FolderChoiceStore.channelsInUse) {
        self.defaults = defaults
        self.inUse = inUse
        choice = defaults.data(forKey: Self.storageKey).flatMap { try? JSONDecoder().decode(FolderChoice.self, from: $0) } ?? FolderChoice()
    }

    func forget(sourceId: String) { choice.forget(sourceId: sourceId) }

    /// What the sources are read under now. The favorites and lists of everyone on this device are kept.
    var rules: FolderRules {
        let choice = choice.effective
        guard !choice.readsAll else { return FolderRules() }
        var kept = inUse()
        for key in ViewerKeys.all("liveTVFavoriteChannelIds", in: defaults) { kept.formUnion(defaults.stringArray(forKey: key) ?? []) }
        for key in ViewerKeys.all(ChannelListStore.storageKey, in: defaults) {
            let saved = SyncMerge.decode(ChannelListStore.Saved.self, defaults.data(forKey: key))
            kept.formUnion(saved?.lists.flatMap(\.channelIds) ?? [])
        }
        return FolderRules(choice: choice, kept: kept)
    }

    private static func channelsInUse() -> Set<String> {
        let store = LiveTVDataStore.shared
        let plans = DeviceRecorder.shared.plans.flatMap { [$0.channelId, $0.archiveChannelId].compactMap(\.self) }
        return Set(store.recentChannelIds + store.scheduledRecordings.compactMap(\.channelId) + plans)
    }
}
