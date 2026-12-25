// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Where each person's own settings are kept. The first person has the plain keys, so nothing moves
/// when a second one is added; the others have the same keys with their id behind.
nonisolated enum ViewerKeys {
    /// Who is using this device. Not synced: the iPad and the Apple TV can be in different hands.
    static let activeKey = "activeViewer"
    private static let separator = "_viewer_"

    /// What each person has of their own.
    static let personal = staysHere.union([
        SportFollowStore.storageKey, ChannelListStore.storageKey, "liveTVFavoriteChannelIds", "liveTVUnfavoritedChannelIds",
        ScoreGuard.enabledKey, ScoreGuard.revealedKey, "trackIntent.subtitle", "trackIntent.subtitleResume", "trackIntent.audio",
    ])

    /// Theirs, and left on the device: habits, a Seerr account (the first person's is in the vault), and what would fill iCloud's small key-value store.
    static let staysHere: Set<String> = [XtreamWatchStore.storageKey, "liveTVRecentChannelIds", "liveTVViewings", SeerrSession.accountKey]

    /// `viewer` is nil for the first person.
    static func key(_ base: String, viewer: String?) -> String { viewer.map { base + separator + $0 } ?? base }

    /// The key of the person now using the app.
    static func current(_ base: String, in defaults: UserDefaults) -> String {
        key(base, viewer: defaults.string(forKey: activeKey))
    }

    /// The plain key of a person's key; any other key as it is.
    static func base(of key: String) -> String {
        guard let range = key.range(of: separator), range.upperBound < key.endIndex else { return key }
        let base = String(key[..<range.lowerBound])
        return personal.contains(base) ? base : key
    }

    /// Everyone's saved keys for `base`.
    static func all(_ base: String, in defaults: UserDefaults) -> [String] {
        [base] + defaults.dictionaryRepresentation().keys.filter { $0 != base && self.base(of: $0) == base }
    }
}
