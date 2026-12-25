// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Which `UserDefaults` keys iCloud carries. An explicit list: a new key does not sync by accident.
nonisolated enum SyncCatalog {
    /// Device-local: this device's switch, and what the mirror last agreed with the cloud.
    static let enabledKey = "iCloudSyncEnabled"
    /// Device-local too: whether sign-ins and Live TV sources go along. On until turned off.
    static let accountsKey = "iCloudSyncAccounts"
    static let stateKey = "iCloudSyncState"
    static let accountStateKey = "iCloudAccountState"
    static let accountPrintKey = "iCloudAccountPrint"
    static let heldKey = "iCloudSyncHeld"

    /// Whether this build carries the iCloud entitlement. A free Apple ID cannot sign it, and CloudKit
    /// stops the app as soon as a container is made without it. Read from the provisioning profile
    /// Xcode embeds; App Store and TestFlight builds carry none and always have the entitlement.
    /// The IPA for sideloading (`build-ipa.yml`) never has it: the profile a sideloading tool embeds
    /// can list iCloud while the signature leaves it out.
    static let cloudAvailable: Bool = Bundle.main.object(forInfoDictionaryKey: "RivuletSideloaded") == nil
        && cloudAvailable(
            profile: Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
                .flatMap { try? Data(contentsOf: $0) })

    /// No profile, or one that cannot be read, counts as available; a readable profile must list
    /// the iCloud services.
    static func cloudAvailable(profile: Data?) -> Bool {
        guard let profile,
              let start = profile.range(of: Data("<?xml".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound..<profile.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                  from: profile.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any] else { return true }
        return entitlements["com.apple.developer.icloud-services"] != nil
    }

    static let exactKeys: Set<String> = [
        // Home and Library
        "showHomeHero", "homeHeroContent", "showLibraryHero", "showLibraryRecentRows",
        "showLibraryRecommendations", "enablePersonalizedRecommendations", "showDiscoverTab", "showWatchlistTab", "showFavoritesTab", "showWatchTogetherTab",
        // Playback
        "autoplayLimit", "autoplayCountdown", "atTheCredits", "promptResumeOrRestart",
        "continueWatchingInstantResume", "pauseScreen", "hidePlaybackControlsOnStart", "themeMusic", "skipPreviewCarousel", "showPosterTitles", "useIntroDB", "cinemaTrailersCount", "playMoviePreRolls",
        "detailRatingSource", "generatedSubtitlesFallback",
        "showSkipIntro", "showSkipRecap", "showSkipAds",
        "autoSkipIntro", "autoSkipRecap", "autoSkipAds",
        SkipLengthKeys.forward, SkipLengthKeys.back,
        // Content filter (not its list source URL, which can embed access)
        "contentFilter.enabled", "contentFilter.profanityStrength", "contentFilter.customWords",
        // Live TV (not recents, viewings or event slots: device habit)
        "liveTVLayout", "combineLiveTVSources", ChannelFailover.enabledKey, "liveTVFavoriteChannelIds", "liveTVUnfavoritedChannelIds",
        "liveTVHiddenPlexServers", "liveTVHideJellyfin", "liveTVHideEmby", IPTVLibraries.shownKey,
        ChannelListStore.storageKey, ChannelNameStore.storageKey,
        // Followed teams and competitions, hidden scores
        SportFollowStore.storageKey, ScoreGuard.enabledKey, ScoreGuard.revealedKey,
        // Who shares the app. What each has of their own is in `ViewerKeys.personal`.
        ViewerStore.storageKey,
        // Servers the user turned off, by machine id
        "plexDisabledServers",
        // Photos
        "photoSlideInterval", "photoSlideTransition", "photoSlidePlaysClips",
        // Music
        "musicLoudnessLeveling",
    ]

    /// Keys stored once per Plex Home profile (`_user_<id>`) or non-Plex server (`_provider_<id>`).
    static let profileFamilies: [String] = [
        "hiddenHomeRowIdentifiers", "homeRowOrder", "homeCollectionPins", "homePlaylistPins", "heroPlaylistPins",
        "homeHeroSources", "showHomeFavoriteMovies", "showHomeFavoriteShows", "showHomeFavoriteAlbums", "showHomeFavoriteChannels", "libraryCollectionPins",
        "hiddenLibraryKeys", "hiddenSidebarLibraries", "sidebarLibraryOrder", "libraryOrder", "libraryOrderAllServers", "librarySortOptions", "libraryViewMode", "libraryUnwatchedOnly",
        "trackIntent.subtitle", "trackIntent.subtitleResume", "trackIntent.audio",
    ]

    /// The words `DiagnosticsReport.settingsSnapshot` redacts by.
    static let secretWords = ["token", "pin", "password", "secret", "url", "server", "address", "user", "email", "name"]

    /// Allowlisted names that hit a secret word and are reviewed to be harmless:
    /// collection and playlist pins, "skip intro" (skIPINtro), machine ids of servers the user switched off,
    /// and the library order across all servers.
    static let reviewedSecretWordKeys: Set<String> = [
        "homeCollectionPins", "homePlaylistPins", "heroPlaylistPins", "libraryCollectionPins", "showSkipIntro", "autoSkipIntro",
        "liveTVHiddenPlexServers", "plexDisabledServers", "libraryOrderAllServers",
    ]

    static func isSynced(_ key: String) -> Bool {
        let base = ViewerKeys.base(of: key)
        if exactKeys.contains(base) { return true }
        if profileFamilies.contains(where: { key.hasPrefix($0 + "_user_") || key.hasPrefix($0 + "_provider_") })
            || profileFamilies.contains(base) { return true }
        for prefix in ["mediaLibrarySort.", "photoLibraryQuery."] where key.hasPrefix(prefix) { return key.count > prefix.count }
        // contentFilter.<category>.enabled
        if key.hasPrefix("contentFilter."), key.hasSuffix(".enabled") {
            let middle = key.dropFirst("contentFilter.".count).dropLast(".enabled".count)
            return !middle.isEmpty && !middle.contains(".")
        }
        return false
    }

    /// Lists of Live TV channel ids. Ids that embed an address or a login stay on the device they were made on.
    static let channelListKeys: Set<String> = ["liveTVFavoriteChannelIds", "liveTVUnfavoritedChannelIds"]

    /// A channel id is "<type>:<source id>:<channel>". Plex and Dispatcharr source ids hold the server address
    /// (which differs per device), and an M3U id from before the re-key held the whole playlist URL, login included.
    /// Anything URL-shaped or carrying a login stays home.
    static func isSyncableChannelId(_ id: String) -> Bool {
        let lower = id.lowercased()
        return !lower.contains("://") && !lower.contains("@") && !lower.contains("password=")
            && !lower.contains("username=") && !lower.contains("?")
    }

    /// The local value as the cloud may see it.
    static func outgoing(_ key: String, _ value: Any) -> Any {
        let key = ViewerKeys.base(of: key)
        if key == ChannelListStore.storageKey {
            return SyncMerge.decode(ChannelListStore.Saved.self, value)
                .flatMap { SyncMerge.encode($0.keeping(isSyncableChannelId)) } ?? value
        }
        if key == ChannelNameStore.storageKey {
            return SyncMerge.decode(ChannelNameStore.Saved.self, value)
                .flatMap { SyncMerge.encode($0.keeping(isSyncableChannelId)) } ?? value
        }
        guard channelListKeys.contains(key), let ids = value as? [String] else { return value }
        return ids.filter(isSyncableChannelId)
    }

    /// What this device keeps after taking the cloud's value: the cloud's ids, then the local ones that stay home.
    static func incoming(_ key: String, cloud: Any?, local: Any?) -> Any? {
        let key = ViewerKeys.base(of: key)
        if key == ChannelListStore.storageKey {
            guard let shared = SyncMerge.decode(ChannelListStore.Saved.self, cloud)?.keeping(isSyncableChannelId) else { return cloud }
            let local = SyncMerge.decode(ChannelListStore.Saved.self, local) ?? .init()
            // A list the cloud no longer has was deleted elsewhere: its home channels go with it.
            let known = Set(shared.lists.map(\.id))
            var home = local.keeping { !isSyncableChannelId($0) }
            home.lists.removeAll { !known.contains($0.id) }
            home.pins.removeAll { if case .list = $0 { true } else { false } }
            return SyncMerge.encode(shared.joined(with: home))
        }
        if key == ChannelNameStore.storageKey {
            guard let shared = SyncMerge.decode(ChannelNameStore.Saved.self, cloud)?.keeping(isSyncableChannelId) else { return cloud }
            let home = SyncMerge.decode(ChannelNameStore.Saved.self, local)?.keeping { !isSyncableChannelId($0) } ?? .init()
            return SyncMerge.encode(shared.joined(with: home))
        }
        guard channelListKeys.contains(key) else { return cloud }
        let shared = (cloud as? [String] ?? []).filter(isSyncableChannelId)
        let home = (local as? [String] ?? []).filter { !isSyncableChannelId($0) }
        let merged = shared + home
        return merged.isEmpty && cloud == nil ? nil : merged
    }

    /// NSUbiquitousKeyValueStore raises on a key over 128 UTF-16 units.
    static func fitsKVS(key: String) -> Bool { key.utf16.count <= 128 }
}
