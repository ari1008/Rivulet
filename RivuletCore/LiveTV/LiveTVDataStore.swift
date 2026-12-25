// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

//
//  LiveTVDataStore.swift
//  Rivulet
//
//  Central state management for Live TV channels and EPG across all sources
//

import Foundation
import Combine
import CryptoKit

@MainActor
class LiveTVDataStore: ObservableObject {
    static let shared = LiveTVDataStore()

    // MARK: - Published State

    /// All channels from all sources, merged and sorted, as the viewer sees them.
    @Published private(set) var channels: [UnifiedChannel] = []

    /// The same channels as their sources gave them. Loading and saving work on these.
    private var lineup: [UnifiedChannel] = [] {
        didSet {
            guard !isShowingPrepared else { return }
            let adults = AdultLock.shared
            if adults.isActive {
                adults.note(Self.adultContent(of: lineup, in: sourceFolders), from: "channels")
            }
            showLineup(names: ChannelNameStore.shared.saved, hidden: FolderLockStore.shared.hidden, adults: adults.shield)
        }
    }
    private var isShowingPrepared = false
    /// Every folder of each IPTV source, those the viewer does not read included (`FolderChoice`).
    @Published private(set) var sourceFolders: [String: [FolderTally]] = [:]
    private var lineupChanges: AnyCancellable?

    /// Current EPG data (channelId -> programs)
    @Published var epg: [String: [UnifiedProgram]] = [:] {
        didSet { epgGeneration += 1; rememberEventSlots() }
    }
    /// Bumped on every guide write, so a merge built off the main actor can tell it went stale.
    private(set) var epgGeneration = 0

    /// Channels whose guide has carried an event slot (a pregame block or "No
    /// game scheduled"), so a guide gap on one means no game is on. Kept
    /// because midweek the loaded window holds no such block.
    private(set) var eventSlotIds: Set<String> = []

    /// When a full load last came back empty with every source failing, per provider set.
    /// Automatic loads wait `epgFailureBackoff` after it: a server still building the guide
    /// it was asked for would only be asked again.
    private var lastEPGFailure: (at: Date, generation: Int)?
    nonisolated static let epgFailureBackoff: TimeInterval = 5 * 60

    /// Whether an automatic load holds off: the same sources failed within `epgFailureBackoff`.
    nonisolated static func waitsAfterFailure(_ failure: (at: Date, generation: Int)?, generation: Int,
                                              now: Date) -> Bool {
        guard let failure, failure.generation == generation else { return false }
        return now.timeIntervalSince(failure.at) < epgFailureBackoff
    }

    /// End of the currently loaded EPG window. `fillGuide` moves it out to
    /// `epgMaxHoursAhead` after each `loadEPG`. nil until the first load completes.
    @Published private(set) var epgLoadedThrough: Date?

    /// How far ahead the guide fills. Plex serves 8 days; providers with less
    /// just return nothing past their end.
    nonisolated static let epgMaxHoursAhead = 192
    /// How far the launch preload fills, until a Live TV screen first appears.
    nonisolated static let epgLaunchHoursAhead = 24
    private var liveTVScreenSeen = false

    /// The fill ceiling in hours ahead of now.
    nonisolated static func fillHorizonHours(liveTVScreenSeen: Bool) -> Int {
        liveTVScreenSeen ? epgMaxHoursAhead : epgLaunchHoursAhead
    }
    /// Hours per background fill request to a server. A guide already read whole is filled in one go: each step
    /// is a new guide for every page to draw, and a rebuild of all of it.
    private static let fillChunkHours = 12
    private var fillStepHours: Int {
        providers.values.allSatisfy { ($0 as? IPTVProvider)?.readsWholeGuide == true } ? Self.epgMaxHoursAhead : Self.fillChunkHours
    }
    private var fillTask: Task<Void, Never>?
    private var keepFreshTask: Task<Void, Never>?
    /// Countries whose free guide the one on screen was built without.
    private var newCountries: Set<String> = []
    private var countriesTask: Task<Void, Never>?
    private lazy var guideCountries = FreeGuideCountries { [weak self] added in
        self?.newCountries.formUnion(added)
        self?.readNewCountries()
    }
    /// VOD players currently up. While any is, the half-day fill holds: the far-off guide (a 16 MB,
    /// ~6 s `/grid` response per half day on a slow PMS) is not needed behind a film, and filling it
    /// then cost the player network and main-actor time. A count, not a flag, so a player that
    /// disappears after the next one started does not resume the fill under it.
    private var playersHoldingGuideFill = 0
    /// Last full `loadEPG`. Past 6 hours a refresh reloads every day, not
    /// just the next hours, so far-off schedule changes show up too.
    private var lastFullEPGLoad: Date?

    /// Channels played lately, newest first: What's On's Recently Watched row.
    @Published private(set) var recentChannelIds: [String] = []

    /// What For You learns from, oldest first. See `LiveSuggestions`.
    private(set) var viewings: [LiveViewing] = []

    /// Channels favorited in Rivulet, from any source, in the viewer's order.
    @Published private(set) var favoriteIds: [String] = [] {
        didSet {
            if !isLoadingFavorites { saveFavorites() }
        }
    }

    /// Reading the saved lists must not write them: an empty default would look like a choice to iCloud.
    private var isLoadingFavorites = false

    /// Source favorites (Plex account favorites) removed in Rivulet. Hidden
    /// here only; the source's own list is left alone.
    @Published private(set) var unfavoritedIds: Set<String> = [] {
        didSet {
            guard !isLoadingFavorites else { return }
            userDefaults.set(unfavoritedIds.sorted(), forKey: unfavoritedKey)
        }
    }

    /// Loading states
    @Published var isLoadingChannels = false
    @Published var isLoadingEPG = false

    /// Error states
    @Published var channelsError: String?
    /// Per-source EPG failures. Populated after a `loadEPG` run that had at
    /// least one provider throw. Used by the Live TV guide to surface a
    /// user-readable "EPG unavailable" banner so users can tell that an empty
    /// guide is caused by a third-party / configuration problem rather than
    /// by Rivulet itself.
    @Published var epgIssues: [EPGFetchIssue] = []

    /// Active provider configurations
    @Published private(set) var sources: [LiveTVSourceInfo] = []
    /// Off when the only source allows one stream at a time: multiview could never show a second channel.
    @Published private(set) var allowsMultiview = true

    /// Plex servers whose DVR the user hid from Live TV (#406); not in `sources`.
    @Published private(set) var hiddenPlexSources: [LiveTVSourceInfo] = []
    /// The machineIdentifier behind each Plex source id, shown or hidden.
    private(set) var plexMachineIDs: [String: String] = [:]

    // MARK: - Private Properties

    private var providers: [String: any LiveTVProvider] = [:] {
        didSet { providersGeneration += 1 }
    }
    /// Bumped when the source set changes. A load started for an older set is
    /// cancelled; one for the current set is waited on (see `loadChannels`).
    private var providersGeneration = 0
    /// What the last run left on disk, shown until the sources answer. Reading a big lineup back takes a
    /// second or so, and a load that fails waits for it to know what it can keep.
    private let diskCache = LiveTVDiskCache()
    private var restoring: Task<Void, Never>?
    /// `channels` or `epg` is still the last run's. Both are then loaded as if they were empty.
    private var showsSavedChannels = false
    private var showsSavedGuide = false
    /// When each source's saved list was read, as on disk.
    private var channelsReadAt: [String: Date] = [:]
    /// Servers and tokens the Plex sources were checked under.
    private var plexSourceKeys: Set<String> = []
    private var plexSync: Task<Void, Never>?
    /// IPTV sources kept from who is here; still saved, back for the people who have them.
    private var withheldIPTVProviders: [String: any LiveTVProvider] = [:]
    /// The person who added each source for themself alone. The home's sources are not in it.
    private(set) var sourceOwners: [String: String] = [:]
    /// The sources playing on this device, and when each last stopped (`isPlayingHere`).
    private var playingHere: [String: Int] = [:]
    private var stoppedHere: [String: Date] = [:]
    private var channelLoad: (task: Task<Void, Never>, generation: Int)?
    private var epgLoad: (task: Task<Void, Never>, generation: Int, channelCount: Int, window: DateInterval)?
    private var backgroundPreloadTask: Task<Void, Never>?

    // MARK: - Freshness tracking

    /// When the channel list and the EPG grid were last successfully loaded.
    /// nil until the first successful load. These drive `refreshIfStale`, the
    /// single entry point every surface uses to decide whether the guide it is
    /// about to show is still trustworthy.
    private(set) var lastChannelsLoad: Date?
    private(set) var lastEPGLoad: Date?

    /// How old the guide may get before a visit re-fetches it. `nonisolated`
    /// because it is a default argument below, and default arguments are
    /// evaluated in the caller's context, so reaching a @MainActor constant
    /// from there is an error under the Swift 6 language mode.
    nonisolated static let defaultMaxAge: TimeInterval = 30 * 60

    /// EPG window a staleness refresh fetches. Matches the guide's own
    /// initial window (EPGTheme.initialGuideHours); `fillGuide` does the rest.
    static let refreshWindowHours = 6

    /// Guards `refreshIfStale` so several surfaces appearing at once (the tab
    /// switching in while a foreground notification lands) run ONE refresh.
    private var staleRefreshTask: Task<Void, Never>?

    let userDefaults = UserDefaults.standard
    /// The person's own, see `ViewerKeys`.
    private var favoritesKey: String { ViewerKeys.current("liveTVFavoriteChannelIds", in: userDefaults) }
    private var unfavoritedKey: String { ViewerKeys.current("liveTVUnfavoritedChannelIds", in: userDefaults) }
    private var recentsKey: String { ViewerKeys.current("liveTVRecentChannelIds", in: userDefaults) }
    private let eventSlotsKey = "liveTVEventSlotChannelIds"
    private var viewingsKey: String { ViewerKeys.current("liveTVViewings", in: userDefaults) }
    private let eventSlotsFile = URL.cachesDirectory.appending(path: "liveTVEventSlots.json")
    let sourcesKey = "liveTVSourceConfigurations"

    // MARK: - Source Configuration (Persistable)

    struct SourceConfiguration: Codable {
        var id: String
        let type: String  // "dispatcharr", "m3u", "xtream", "plex"
        let name: String
        let baseURL: String?
        /// Kept in the Keychain (`playlistURLKey`); here only if the Keychain refused it.
        var m3uURL: String?
        var epgURL: String?
        var apiToken: String?

        /// Dispatcharr channel profile, nil for every channel. Optional so that
        /// source configurations written before this field existed still decode:
        /// a missing key leaves it nil, which is the previous all-channels
        /// behavior.
        var channelProfile: String?
        /// Xtream Codes or Tvheadend account name. Its password is in the Keychain (`apiTokenKey`).
        var username: String?
        /// Tvheadend: whether the login may record, nil when unknown.
        var canRecord: Bool?
        /// Dispatcharr: whether to list its own channels; nil leaves it to `IPTVProvider.isRecorderOnly`.
        var showsChannels: Bool?
        /// The person whose own source it is (`Viewer.id`), nil for the home's.
        var owner: String?

        init(id: String, type: String, name: String, baseURL: String?, m3uURL: String?,
             epgURL: String?, apiToken: String?, channelProfile: String? = nil, username: String? = nil,
             canRecord: Bool? = nil, showsChannels: Bool? = nil) {
            self.username = username
            self.showsChannels = showsChannels
            self.canRecord = canRecord
            self.id = id
            self.type = type
            self.name = name
            self.baseURL = baseURL
            self.m3uURL = m3uURL
            self.epgURL = epgURL
            self.apiToken = apiToken
            self.channelProfile = channelProfile
        }
    }

    // MARK: - Source Info

    struct LiveTVSourceInfo: Identifiable, Sendable {
        let id: String
        let sourceType: LiveTVSourceType
        let displayName: String
        let channelCount: Int
        let isConnected: Bool
        let lastSync: Date?

        /// Dispatcharr channel profile scoping this source, nil for all channels.
        /// Shown read-only on the source detail page so a user can tell at a
        /// glance why they are seeing a subset of their channels.
        var channelProfile: String?
        /// Whether a source that records lists its own channels too; nil where there is no choice.
        var showsChannels: Bool?

        /// It only records the channels of another source.
        var isRecorderOnly: Bool { showsChannels == false }
    }

    // MARK: - EPG Errors

    /// A user-facing description of a single failed EPG fetch. Produced from
    /// the thrown error in `loadEPG` so the Live TV guide view can distinguish
    /// "third-party EPG server is down" from "Rivulet is broken".
    struct EPGFetchIssue: Identifiable, Equatable, Sendable {
        let id = UUID()
        let sourceId: String
        let sourceName: String
        let reason: String
    }

    // MARK: - Computed Properties

    /// Check if any source of channels is configured
    var hasConfiguredSources: Bool {
        !providers.values.allSatisfy(Self.recordsOnly)
    }

    /// The sources that give channels.
    var channelSources: [LiveTVSourceInfo] { sources.filter { !$0.isRecorderOnly } }

    private static func recordsOnly(_ provider: any LiveTVProvider) -> Bool {
        (provider as? IPTVProvider)?.isRecorderOnly == true
    }

    private static func showsChannels(_ provider: any LiveTVProvider) -> Bool? {
        guard let provider = provider as? IPTVProvider, provider.sourceType == .dispatcharr, provider.supportsRecording else { return nil }
        return !provider.isRecorderOnly
    }

    // MARK: - Initialization

    private init() {
        secureSavedM3USources()
        loadPersonal()
        eventSlotIds = Self.loadEventSlots(from: eventSlotsFile, migrating: userDefaults, key: eventSlotsKey)
        lineupChanges = ChannelNameStore.shared.$saved.removeDuplicates()
            .combineLatest(FolderLockStore.shared.$hidden.removeDuplicates(), AdultLock.shared.$shield.removeDuplicates())
            .dropFirst()
            .sink { [weak self] in self?.showLineup(names: $0, hidden: $1, adults: $2) }
        loadSavedSources()
        restoring = Task { await restoreFromDisk() }
        observeAppLifecycle()
        plexContentTokenChanged()
    }

    // MARK: - What the viewer sees

    private func showLineup(names: ChannelNameStore.Saved, hidden: Set<ChannelFolder>, adults: AdultShield) {
        channels = LineupRules(names: names, hidden: hidden, adults: adults).applied(to: lineup)
    }

    /// What decides which channels show, and under what name.
    private struct LineupRules: Equatable, Sendable {
        let names: ChannelNameStore.Saved
        let hidden: Set<ChannelFolder>
        let adults: AdultShield

        nonisolated func applied(to lineup: [UnifiedChannel]) -> [UnifiedChannel] {
            let isWhole = hidden.isEmpty && !adults.isUp
            return names.applied(to: isWhole ? lineup : lineup.filter { !hidden.holds($0) && !adults.hides($0) })
        }
    }

    private var lineupRules: LineupRules {
        LineupRules(names: ChannelNameStore.shared.saved, hidden: FolderLockStore.shared.hidden, adults: AdultLock.shared.shield)
    }

    /// Puts a lineup in place with the filtering done off the main actor: over 50,000 channels it held the screen for
    /// half a second. `isStillWanted` is asked last, as something newer may have landed meanwhile. The lineup and what
    /// shows of it change together, under the locks as they are at that moment.
    private func show(_ new: [UnifiedChannel], if isStillWanted: @MainActor () -> Bool = { true }) async {
        if AdultLock.shared.isActive {
            let found = await Task.detached { [sourceFolders] in Self.adultContent(of: new, in: sourceFolders) }.value
            guard isStillWanted() else { return }
            AdultLock.shared.note(found, from: "channels")
        }
        let rules = lineupRules
        let shown = await Task.detached { rules.applied(to: new) }.value
        guard isStillWanted() else { return }
        guard rules == lineupRules else {
            lineup = new
            return
        }
        isShowingPrepared = true
        lineup = new
        isShowingPrepared = false
        channels = shown
    }

    /// Judged on whole folders: of one that is not read, a favorite may be all the lineup has.
    nonisolated static func adultContent(of lineup: [UnifiedChannel], in folders: [String: [FolderTally]]) -> AdultContent.Found {
        let others = FolderReader.folders(of: lineup.filter { !$0.sourceType.followsServer && folders[$0.sourceId] == nil })
        let tallies = [others, folders].flatMap { $0.values.joined() }
        return AdultContent.found(counts: Dictionary(tallies.map { ($0.folder, ($0.channels, $0.adult)) }, uniquingKeysWith: { first, _ in first }))
    }

    /// True when a source's folders changed.
    @discardableResult
    private func noteFolders() async -> Bool {
        var folders: [String: [FolderTally]] = [:]
        for (id, provider) in providers {
            guard let read = await (provider as? IPTVProvider)?.folders, !read.isEmpty else { continue }
            folders[id] = read
        }
        // A source that failed keeps what is known of it.
        let new = sourceFolders.merging(folders) { $1 }.filter { providers[$0.key] != nil }
        guard new != sourceFolders else { return false }
        sourceFolders = new
        return true
    }

    /// Reads the sources again after the viewer chose other folders.
    func readChosenFolders() async {
        for provider in providers.values { await (provider as? IPTVProvider)?.discardGuideCache() }
        await refreshChannels()
        await loadEPG(startDate: Date(), hours: Self.refreshWindowHours, force: true)
    }

    /// Behind the folders' code or the adult lock.
    static func isLocked(_ channel: UnifiedChannel) -> Bool {
        FolderLockStore.shared.hidden.holds(channel) || AdultLock.shared.shield.hides(channel)
    }

    /// The sources gave channels, though all of them may sit in locked folders.
    var hasChannels: Bool { !lineup.isEmpty }

    /// Found in a locked folder too: a recording planned there still has to run.
    func channel(withId id: String) -> UnifiedChannel? { lineup.first { $0.id == id } }

    // MARK: - Saved lineup

    /// Sources whose channels are saved on this device. A server's own Live TV follows its sign-in, so it is left
    /// out, and a recorder has none.
    private var savedSourceIds: Set<String> {
        Set(providers.lazy.filter { !$0.value.sourceType.followsServer && !Self.recordsOnly($0.value) }.map(\.key))
    }

    private func restoreFromDisk() async {
        guard !savedSourceIds.isEmpty else {
            // Nothing will replace a lineup saved before the only source became a recorder.
            if !providers.isEmpty, !hasConfiguredSources { await diskCache.clear() }
            return
        }
        async let guide = diskCache.guide()
        let saved = await diskCache.lineup()
        // Asked again after each wait: a source may have left, or the real list may be in already.
        guard lineup.isEmpty, lastChannelsLoad == nil else { return }
        let sources = savedSourceIds
        let kept = saved.channels.filter { sources.contains($0.sourceId) }
        guard !kept.isEmpty else { return }
        // An earlier version saved no folders, and read them all.
        let read = saved.folders ?? [:]
        let missing = await Task.detached { FolderReader.folders(of: kept.filter { read[$0.sourceId] == nil }) }.value
        let folders = read.filter { sources.contains($0.key) }.merging(missing) { first, _ in first }
        guard lineup.isEmpty, lastChannelsLoad == nil else { return }
        sourceFolders = folders
        await show(kept) { lineup.isEmpty && lastChannelsLoad == nil && savedSourceIds == sources }
        guard !lineup.isEmpty, lastChannelsLoad == nil else { return }
        showsSavedChannels = true
        for (id, channels) in Dictionary(grouping: kept, by: \.sourceId) {
            guard let readAt = saved.readAt[id] else { continue }
            let rules = FolderRules(choice: saved.choices?[id] ?? FolderChoice(), kept: FolderChoiceStore.shared.rules.kept)
            await (providers[id] as? IPTVProvider)?.adopt(channels, readAt: readAt, folders: folders[id] ?? [], rules: rules)
        }
        channelsReadAt = saved.readAt
        guard let guide = await guide, epg.isEmpty, lastEPGLoad == nil else { return }
        let ids = Set(lineup.map(\.id))
        epg = guide.programs.filter { ids.contains($0.key) }
        epgLoadedThrough = guide.through
        showsSavedGuide = !epg.isEmpty
        DiagLog.notice(.liveTV, "Live TV restored: \(lineup.count) channels, \(epg.count) with a guide")
    }

    private func saveChannelsToDisk() {
        let sources = savedSourceIds, channels = lineup
        let saved = providers.filter { sources.contains($0.key) }.compactMapValues { $0 as? IPTVProvider }
        guard !sources.isEmpty else { return }
        Task { [diskCache] in
            var readAt: [String: Date] = [:], folders: [String: [FolderTally]] = [:], choices: [String: FolderChoice] = [:]
            for (id, provider) in saved {
                readAt[id] = await provider.lastChannelFetch
                folders[id] = await provider.folders
                choices[id] = await provider.readRules.choice
            }
            // The same lists as on disk: a launch or a visit that read nothing.
            guard readAt != channelsReadAt else { return }
            channelsReadAt = readAt
            let lineup = LiveTVDiskCache.Lineup(channels: channels.filter { sources.contains($0.sourceId) },
                                                readAt: readAt, folders: folders, choices: choices)
            await Task.detached(priority: .utility) { await diskCache.save(lineup) }.value
        }
    }

    private func saveGuideToDisk() {
        guard !showsSavedGuide, !epg.isEmpty, let through = epgLoadedThrough else { return }
        let sources = savedSourceIds, channels = lineup, epg = epg
        guard !sources.isEmpty else { return }
        Task.detached(priority: .utility) { [diskCache] in
            let ids = Set(channels.lazy.filter { sources.contains($0.sourceId) }.map(\.id))
            await diskCache.save(guide: epg, through: through, for: ids)
        }
    }

    // MARK: - Freshness / refresh

    /// True when the guide on screen can't be trusted: fetched more than `maxAge`
    /// ago, or the loaded EPG window no longer reaches now (after a long sleep the
    /// grid renders empty with `epg` non-empty). An empty store is always stale.
    func isStale(maxAge: TimeInterval = defaultMaxAge, now: Date = Date()) -> Bool {
        if lineup.isEmpty || epg.isEmpty { return true }
        guard let lastEPGLoad, let lastChannelsLoad else { return true }
        if now.timeIntervalSince(lastEPGLoad) > maxAge { return true }
        if now.timeIntervalSince(lastChannelsLoad) > maxAge { return true }
        if let through = epgLoadedThrough, through <= now { return true }
        return false
    }

    /// Re-fetches channels and EPG when `isStale`; cheap to call on every arrival
    /// and foreground. Concurrent callers share one refresh, because two
    /// overlapping EPG fetches cancel each other through `epgLoad`.
    func refreshIfStale(maxAge: TimeInterval = defaultMaxAge) async {
        guard !providers.isEmpty else { return }
        if let staleRefreshTask {
            await staleRefreshTask.value
            return
        }
        guard isStale(maxAge: maxAge) else { return }

        let task = Task { [weak self] in
            guard let self else { return }
            // Channels first: the EPG fetch is keyed by the channel list, so
            // a source whose line-up changed needs the new list in hand.
            let count = self.lineup.count
            await self.loadChannels()
            guard !self.lineup.isEmpty else { return }
            let now = Date()
            let near = now.addingTimeInterval(Double(Self.refreshWindowHours) * 3600)
            if self.epg.isEmpty || self.lineup.count != count || (self.epgLoadedThrough ?? now) <= near
                || now.timeIntervalSince(self.lastFullEPGLoad ?? .distantPast) > 6 * 3600 {
                await self.loadEPG(startDate: now, hours: Self.refreshWindowHours)
            } else if await self.mergeEPG(from: now, to: near) {
                // The far days stay; only the next hours are re-read for changes.
                self.lastEPGLoad = Date()
            }
        }
        staleRefreshTask = task
        await task.value
        staleRefreshTask = nil
    }

    /// Re-checks the guide every 10 minutes while the app is open, so a guide
    /// left on screen (or behind the player) keeps moving forward.
    private func keepGuideFresh() {
        guard keepFreshTask == nil else { return }
        keepFreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.defaultMaxAge / 3))
                await self?.refreshIfStale()
                self?.fillGuide()
            }
        }
    }

    /// The fill waits this long after a load, so the far days never compete with the first paint.
    nonisolated static let fillStartDelay: Duration = .seconds(30)

    /// Pulls the rest of the guide in half-day requests after the first
    /// window paints. Stops at the ceiling or on a failure; the next refresh
    /// starts it again.
    private func fillGuide() {
        guard fillTask == nil, !epg.isEmpty, playersHoldingGuideFill == 0 else { return }
        fillTask = Task { [weak self] in
            try? await Task.sleep(for: Self.fillStartDelay)
            // Rests as long as each chunk took, so a slow server is never asked back to back.
            while !Task.isCancelled {
                let started = ContinuousClock.now
                guard await self?.extendEPG() == true else { break }
                try? await Task.sleep(for: ContinuousClock.now - started)
            }
            // A cancelled fill was already replaced by `loadEPG`, or paused for playback.
            if !Task.isCancelled {
                self?.fillTask = nil
                self?.saveGuideToDisk()
            }
        }
    }

    /// Holds the half-day fill while a VOD title plays and picks it up where it stopped once the last
    /// player is gone. The near-term refresh keeps running, so a guide behind the player still moves
    /// forward. Each `beginPlaybackGuideHold` is matched by one `endPlaybackGuideHold`.
    func beginPlaybackGuideHold() {
        playersHoldingGuideFill += 1
        fillTask?.cancel()
        fillTask = nil
    }

    func endPlaybackGuideHold() {
        guard playersHoldingGuideFill > 0 else { return }
        playersHoldingGuideFill -= 1
        if playersHoldingGuideFill == 0 { fillGuide() }
    }

    /// Refresh the guide when the app returns to the foreground. tvOS suspends
    /// for long stretches, so this is the most common way the grid goes stale.
    private func observeAppLifecycle() {
        NotificationCenter.default.addObserver(
            forName: HostPlatform.willEnterForeground,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                // A server that was down at launch gets its DVR found now.
                self?.plexContentTokenChanged()
                await self?.refreshIfStale()
            }
        }
        NotificationCenter.default.addObserver(forName: .liveTVGuideRenewed, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.loadEPG(startDate: Date(), hours: Self.refreshWindowHours) }
        }
    }

    // MARK: - Source Management

    static func dispatcharrSourceId(for baseURL: URL) -> String { "dispatcharr:\(baseURL.absoluteString)" }

    /// Add a Dispatcharr source
    func addDispatcharrSource(baseURL: URL, name: String, apiToken: String? = nil,
                              channelProfile: String? = nil, showsChannels: Bool? = nil) async {
        let sourceId = Self.dispatcharrSourceId(for: baseURL)
        let provider = IPTVProvider(
            dispatcharrURL: baseURL,
            sourceId: sourceId,
            displayName: name,
            apiToken: apiToken,
            channelProfile: channelProfile,
            showsChannels: showsChannels
        )
        // Turned into a recorder by another device: its channels leave with their saved copy.
        if provider.isRecorderOnly { dropSources([sourceId]) }
        providers[sourceId] = provider
        saveSources()
        await updateSourceInfo()
    }

    /// Lists a recorder's own channels, or takes them away again. The task ends once the lineup is loaded.
    @discardableResult
    func setShowsChannels(_ shows: Bool, ofSource id: String) -> Task<Void, Never>? {
        guard let old = providers[id] as? IPTVProvider, let url = old.baseURL, Self.showsChannels(old) == !shows else { return nil }
        if let index = sources.firstIndex(where: { $0.id == id }) { sources[index].showsChannels = shows }
        return Task {
            await addDispatcharrSource(baseURL: url, name: old.displayName, apiToken: old.apiToken,
                                       channelProfile: old.channelProfile, showsChannels: shows)
            await loadChannels()
            await loadEPG()
        }
    }

    /// Add a generic M3U source
    func addM3USource(m3uURL: URL, epgURL: URL?, name: String) async {
        let sourceId = Self.m3uSourceId(for: m3uURL)
        let provider = IPTVProvider(
            m3uURL: m3uURL,
            epgURL: epgURL,
            sourceId: sourceId,
            displayName: uniqueName(name, replacing: sourceId)
        )
        providers[sourceId] = provider
        saveSources()
        await updateSourceInfo()
    }

    /// A second source with a taken name becomes "IPTV 2", so the two stay apart in lists.
    private func uniqueName(_ name: String, replacing id: String) -> String {
        let taken = Set(providers.filter { $0.key != id }.map(\.value.displayName))
        var candidate = name
        var n = 2
        while taken.contains(candidate) { candidate = "\(name) \(n)"; n += 1 }
        return candidate
    }

    /// Add an Xtream Codes source. Re-adding the same login replaces it.
    func addXtreamSource(account: XtreamAccount, name: String) async {
        let sourceId = Self.xtreamSourceId(for: account)
        providers[sourceId] = IPTVProvider(xtream: account, sourceId: sourceId, displayName: uniqueName(name, replacing: sourceId))
        saveSources()
        await updateSourceInfo()
    }

    /// Add a Tvheadend source. Re-adding the same login replaces it.
    func addTvheadendSource(account: TvheadendAccount, name: String, canRecord: Bool? = nil) async {
        let sourceId = Self.tvheadendSourceId(for: account)
        providers[sourceId] = IPTVProvider(tvheadend: account, sourceId: sourceId, displayName: name, canRecord: canRecord)
        saveSources()
        await updateSourceInfo()
    }

    /// From a hash of the server and username, so neither ends up in channel ids.
    /// Anonymous and signed-in sources on one server stay apart.
    static func tvheadendSourceId(for account: TvheadendAccount) -> String {
        let key = account.server.absoluteString.lowercased() + "\n" + (account.username ?? "")
        return "tvheadend:" + SHA256.hash(data: Data(key.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// From a hash of the server and username, so neither ends up in channel ids.
    static func xtreamSourceId(for account: XtreamAccount) -> String {
        let key = account.server.absoluteString.lowercased() + "\n" + account.username
        return "xtream:" + SHA256.hash(data: Data(key.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    #if DEBUG
    /// DEBUG launch hooks: a source for this run only, never saved.
    func debugAddTransientSource(_ provider: any LiveTVProvider) {
        providers[provider.sourceId] = provider
    }
    #endif

    /// Whether a source with this id is in use.
    func hasSource(id: String) -> Bool { providers[id] != nil }
    /// Whether it is in the app, and not for who is here.
    func isWithheld(id: String) -> Bool { withheldIPTVProviders[id] != nil }
    /// The same for the provider of its films and series.
    func isWithheld(iptvProvider id: String) -> Bool {
        withheldIPTVProviders.values.contains {
            ($0 as? IPTVProvider)?.xtreamLogin.map { IPTVLibraries.providerID(ofSource: Self.xtreamSourceId(for: $0)) } == id
        }
    }

    /// A source's login to an Xtream panel, for its films and series (`IPTVLibraries`).
    struct XtreamLogin: Equatable {
        let id: String
        let name: String
        let account: XtreamAccount
    }

    /// Each panel once: a playlist address often holds the same login as an Xtream source.
    var xtreamLogins: [XtreamLogin] {
        // Their films rarely say what age they are for.
        guard ViewerStore.shared.childAge == nil else { return [] }
        let logins = providers.values.compactMap { $0 as? IPTVProvider }.compactMap { provider in
            provider.xtreamLogin.map { XtreamLogin(id: Self.xtreamSourceId(for: $0), name: provider.displayName, account: $0) }
        }
        return Dictionary(logins.map { ($0.id, $0) }, uniquingKeysWith: { first, second in first.name <= second.name ? first : second })
            .values.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    /// How many streams a source's subscription allows at a time; nil when it does not say.
    func streamLimit(ofSource id: String) async -> Int? { await providers[id]?.streamLimit() }
    func streamsInUse(ofSource id: String) async -> (open: Int, limit: Int)? { await providers[id]?.streamsInUse() }

    /// Installs the source that follows a signed-in server (Plex DVR, another
    /// kind's Live TV) in place of any of `type`, or just removes them. Never saved.
    func setServerSource(_ provider: (any LiveTVProvider)?, of type: LiveTVSourceType) {
        let stale = Set(providers.filter { $0.value.sourceType == type }.keys)
        guard provider != nil || !stale.isEmpty else { return }
        dropSources(stale)
        if let provider { providers[provider.sourceId] = provider }
        reloadSources()
    }

    /// Removes a source here. Without a scope, other devices keep it and it stays out of this one.
    func removeSource(id: String, scope: SignOutScope? = nil) async {
        // First: the local removal ends in network probes, and a sync that runs before this is recorded would bring the source back.
        CloudSync.shared.signedOut(accountID: Self.syncID(forSource: id), identity: nil, scope: scope ?? .thisDevice)
        await removeSourceLocally(id: id)
    }

    /// Removes a source without telling iCloud (another device removed it).
    func removeSourceLocally(id: String) async {
        withheldIPTVProviders.removeValue(forKey: id)
        KeychainHelper.delete(Self.apiTokenKey(sourceId: id))
        KeychainHelper.delete(Self.playlistURLKey(sourceId: id))
        KeychainHelper.delete(Self.guideURLKey(sourceId: id))
        FolderLockStore.shared.forget(sourceId: id)
        FolderChoiceStore.shared.forget(sourceId: id)
        AdultLock.shared.forget(sourceId: id, isLast: !providers.contains { $0.key != id && $0.value is IPTVProvider } && withheldIPTVProviders.isEmpty)
        dropSources([id])
        saveSources()
        await updateSourceInfo()
    }

    /// Takes these sources' providers, channels and guide out of use.
    private func dropSources(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        // The saved lineup holds the source's address and login: the next load saves what is left.
        if !savedSourceIds.isDisjoint(with: ids) {
            channelsReadAt = [:]
            Task { await diskCache.clear() }
        }
        for id in ids { providers.removeValue(forKey: id) }
        sourceFolders = sourceFolders.filter { !ids.contains($0.key) }
        // Collected before the channels go, or there is nothing left to purge.
        let removed = Set(lineup.lazy.filter { ids.contains($0.sourceId) }.map(\.id))
        lineup.removeAll { ids.contains($0.sourceId) }
        if epg.keys.contains(where: removed.contains) {
            epg = epg.filter { !removed.contains($0.key) }
        }
    }

    private func reloadSources() {
        listSources()
        Task {
            await loadChannels()
            await loadEPG()
        }
    }

    // MARK: - Source Persistence

    /// Load saved source configurations and recreate providers
    private func loadSavedSources() {
        guard let data = userDefaults.data(forKey: sourcesKey),
              var configs = try? JSONDecoder().decode([SourceConfiguration].self, from: data) else {
            print("📺 LiveTVDataStore: No saved sources found")
            return
        }
        if Self.moveAPITokensToKeychain(&configs), let data = try? JSONEncoder().encode(configs) {
            userDefaults.set(data, forKey: sourcesKey)
        }

        sourceOwners = Dictionary(configs.compactMap { config in config.owner.map { (config.id, $0) } }, uniquingKeysWith: { $1 })
        for config in configs {
            switch config.type {
            case "dispatcharr":
                if let urlString = config.baseURL, let url = URL(string: urlString) {
                    let provider = IPTVProvider(
                        dispatcharrURL: url,
                        sourceId: config.id,
                        displayName: config.name,
                        apiToken: KeychainHelper.get(Self.apiTokenKey(sourceId: config.id)) ?? config.apiToken,
                        channelProfile: config.channelProfile,
                        showsChannels: config.showsChannels
                    )
                    providers[config.id] = provider
                }

            case "m3u":
                if let m3uString = KeychainHelper.get(Self.playlistURLKey(sourceId: config.id)) ?? config.m3uURL,
                   let m3uURL = URL(string: m3uString) {
                    let epgURL = (KeychainHelper.get(Self.guideURLKey(sourceId: config.id)) ?? config.epgURL)
                        .flatMap { URL(string: $0) }
                    let provider = IPTVProvider(
                        m3uURL: m3uURL,
                        epgURL: epgURL,
                        sourceId: config.id,
                        displayName: config.name
                    )
                    providers[config.id] = provider
                }

            case "xtream":
                if let server = config.baseURL.flatMap(URL.init(string:)), let username = config.username,
                   let password = KeychainHelper.get(Self.apiTokenKey(sourceId: config.id)) ?? config.apiToken {
                    providers[config.id] = IPTVProvider(
                        xtream: XtreamAccount(server: server, username: username, password: password),
                        sourceId: config.id, displayName: config.name)
                }

            case "tvheadend":
                if let server = config.baseURL.flatMap(URL.init(string:)) {
                    let password = config.username.flatMap { _ in
                        KeychainHelper.get(Self.apiTokenKey(sourceId: config.id)) ?? config.apiToken
                    }
                    providers[config.id] = IPTVProvider(
                        tvheadend: TvheadendAccount(server: server, username: config.username, password: password),
                        sourceId: config.id, displayName: config.name, canRecord: config.canRecord)
                }

            default:
                // "plex" is saved by builds that added Plex by hand; the
                // source now follows the server (`plexContentTokenChanged`).
                break
            }
        }

        applyProfileRestrictions()
        listSources()
        if configs.contains(where: { $0.type == "plex" }) { saveSources() }
    }

    /// Moves the IPTV sources that are not for who is here out of reach, and brings theirs back. A content-limited
    /// profile has none, a person their own and, if they were given Live TV, the home's. True when that changed anything.
    @discardableResult
    private func applyProfileRestrictions() -> Bool {
        let isLimited = PlexUserProfileManager.shared.isContentLimitedProfile
        func isTheirs(_ id: String) -> Bool {
            guard !isLimited else { return false }
            return sourceOwners[id].map { $0 == ViewerStore.shared.activeID } ?? ViewerStore.shared.seesLiveTV
        }
        // A server's source leaves with the server (`OtherServerKind.configureLiveTV`).
        let leaving = providers.filter { !$0.value.sourceType.followsServer && !isTheirs($0.key) }
        let coming = withheldIPTVProviders.filter { isTheirs($0.key) }
        guard !leaving.isEmpty || !coming.isEmpty else { return false }
        withheldIPTVProviders = withheldIPTVProviders.filter { coming[$0.key] == nil }.merging(leaving) { $1 }
        dropSources(Set(leaving.keys))
        providers.merge(coming) { current, _ in current }
        return true
    }

    // MARK: - Whose source

    private var savedSourceIDs: Set<String> {
        Set(providers.filter { !$0.value.sourceType.followsServer }.keys).union(withheldIPTVProviders.keys)
    }

    /// Whether who is here may change or remove this source: the first person the home's, the others their own.
    func isManagedHere(_ id: String) -> Bool {
        sourceOwners[id].map { $0 == ViewerStore.shared.activeID } ?? ViewerStore.shared.isManager
    }

    /// Runs `add`; what it adds is for the person here alone, unless that is the first one. Throws when the home
    /// already has that source, and leaves it as it was.
    func addingForWhoIsHere(id: String, _ add: () async -> Void) async throws {
        let viewers = ViewerStore.shared
        guard !viewers.isManager else {
            // The first person takes a source someone had for themself into the home's.
            sourceOwners[id] = nil
            withheldIPTVProviders[id] = nil
            return await add()
        }
        guard !savedSourceIDs.contains(id) || sourceOwners[id] == viewers.activeID else {
            throw LiveTVConnectError.source(String(localized: "This source is already in the app. Ask \(viewers.first?.name ?? "") to give you Live TV."))
        }
        sourceOwners[id] = viewers.activeID
        await add()
    }

    /// Another device says whose source this is.
    func setOwner(_ owner: String?, ofSource id: String) { sourceOwners[id] = owner }

    /// Whether what was just added is not for who is here.
    func withholdOthersSources() { if applyProfileRestrictions() { reloadSources() } }

    /// A person is gone, and their own sources with them.
    func removeSources(of viewer: String) {
        let theirs = sourceOwners.filter { $0.value == viewer }.keys
        Task { for id in theirs { await removeSource(id: id, scope: .everywhere) } }
    }

    // MARK: - Played on this device

    /// Whether this source plays here, or stopped so little ago that the panel may still count it.
    func isPlayingHere(_ sourceID: String, at date: Date = Date()) -> Bool {
        playingHere[sourceID, default: 0] > 0 || stoppedHere[sourceID].map { date.timeIntervalSince($0) < 45 } ?? false
    }

    private func stoppedPlaying(_ sourceID: String) {
        playingHere[sourceID, default: 1] -= 1
        stoppedHere[sourceID] = Date()
    }

    /// Lists the sources now, so the sidebar's Live TV tab exists at once; the
    /// connection probe behind `updateSourceInfo` can take tens of seconds.
    private func listSources() {
        sources = providers.map { id, provider in
            LiveTVSourceInfo(id: id, sourceType: provider.sourceType, displayName: provider.displayName,
                             channelCount: 0, isConnected: false, lastSync: nil,
                             channelProfile: (provider as? IPTVProvider)?.channelProfile,
                             showsChannels: Self.showsChannels(provider))
        }.sorted { $0.displayName < $1.displayName }

        // Update source info (async but we don't wait)
        Task {
            await updateSourceInfo()
        }
    }

    /// The Plex content token or the account's servers changed (sign-in,
    /// sign-out, server or profile switch): each server whose `/livetv/dvrs`
    /// lists a DVR is a Plex source, found again under the new tokens. IPTV
    /// sources hold no Plex token and only move for a content-limited profile.
    func plexContentTokenChanged() {
        let restrictionsChanged = applyProfileRestrictions()
        let auth = PlexAuthManager.shared
        let sees = ViewerStore.shared.seesLiveTV
        var servers: [(key: String, url: String, token: String, name: String, machineID: String?)] = []
        if sees, let key = Self.plexSourceKey(serverURL: auth.selectedServerURL, token: auth.selectedServerToken),
           let url = auth.selectedServerURL, let token = auth.selectedServerToken {
            servers.append((key, url, token, auth.savedServerName ?? "Plex", auth.selectedServerMachineID))
        }
        for extra in PlexExtraServers.shared.current where sees {
            guard let token = PlexExtraServers.shared.token(for: extra),
                  let key = Self.plexSourceKey(serverURL: extra.url, token: token) else { continue }
            servers.append((key, extra.url, token, extra.name, extra.machineID))
        }
        // Hiding a server changes its key, so a toggle resyncs like a sign-in.
        let hidden = hiddenPlexServerIDs
        servers = servers.map { server in
            guard let id = server.machineID, hidden.contains(id) else { return server }
            return (server.key + "\nhidden", server.url, server.token, server.name, id)
        }
        let keys = Set(servers.map(\.key))
        if !keys.isEmpty, keys == plexSourceKeys {
            if restrictionsChanged { reloadSources() }
            return
        }
        plexSync?.cancel()
        plexSourceKeys = []
        plexMachineIDs = [:]
        hiddenPlexSources = []
        let stale = Set(providers.filter { $0.value.sourceType == .plex }.keys)
        dropSources(stale)
        guard !servers.isEmpty else {
            if restrictionsChanged || !stale.isEmpty { reloadSources() }
            return
        }
        plexSync = Task { [weak self] in
            let hasDVR = await withTaskGroup(of: (Int, Bool).self) { group in
                for (index, server) in servers.enumerated() {
                    group.addTask { (index, await PlexLiveTVProvider.checkAvailability(serverURL: server.url, authToken: server.token)) }
                }
                return await group.reduce(into: Set<Int>()) { if $1.1 { $0.insert($1.0) } }
            }
            guard let self, !Task.isCancelled else { return }
            for index in hasDVR.sorted() {
                let server = servers[index]
                let provider = PlexLiveTVProvider(serverURL: server.url, authToken: server.token, serverName: server.name)
                if let id = server.machineID {
                    plexMachineIDs[provider.sourceId] = id
                    if hidden.contains(id) {
                        hiddenPlexSources.append(LiveTVSourceInfo(
                            id: provider.sourceId, sourceType: .plex, displayName: provider.displayName,
                            channelCount: 0, isConnected: false, lastSync: nil))
                        continue
                    }
                }
                providers[provider.sourceId] = provider
            }
            plexSourceKeys = keys
            if !hasDVR.isEmpty || restrictionsChanged || !stale.isEmpty { reloadSources() }
        }
    }

    static let hiddenPlexServersKey = "liveTVHiddenPlexServers"

    private var hiddenPlexServerIDs: Set<String> {
        Set(userDefaults.stringArray(forKey: Self.hiddenPlexServersKey) ?? [])
    }

    func isPlexLiveTVHidden(machineID: String) -> Bool {
        hiddenPlexServerIDs.contains(machineID)
    }

    /// Shows or hides a Plex server's DVR in Live TV; `plexSourcesSynced` waits for the result.
    func setPlexLiveTVHidden(_ hide: Bool, machineID: String) {
        var ids = hiddenPlexServerIDs
        if hide { ids.insert(machineID) } else { ids.remove(machineID) }
        userDefaults.set(ids.sorted(), forKey: Self.hiddenPlexServersKey)
        plexContentTokenChanged()
    }

    func plexSourcesSynced() async {
        await plexSync?.value
    }

    /// What the Plex source is confirmed under; nil without a content token.
    nonisolated static func plexSourceKey(serverURL: String?, token: String?) -> String? {
        guard let serverURL, let token else { return nil }
        return serverURL + "\n" + token
    }

    /// Save current source configurations to UserDefaults
    private func saveSources() {
        var configs: [SourceConfiguration] = []
        defer { sourceOwners = sourceOwners.filter { savedSourceIDs.contains($0.key) } }

        for (id, provider) in providers.merging(withheldIPTVProviders, uniquingKeysWith: { current, _ in current }) {
            switch provider.sourceType {
            case .dispatcharr:
                if let iptvProvider = provider as? IPTVProvider {
                    configs.append(SourceConfiguration(
                        id: id,
                        type: "dispatcharr",
                        name: provider.displayName,
                        baseURL: iptvProvider.baseURL?.absoluteString,
                        m3uURL: nil,
                        epgURL: nil,
                        apiToken: Self.storeAPIToken(iptvProvider.apiToken, sourceId: id),
                        channelProfile: iptvProvider.channelProfile,
                        showsChannels: iptvProvider.showsChannels
                    ))
                }

            case .genericM3U:
                if let iptvProvider = provider as? IPTVProvider {
                    configs.append(SourceConfiguration(
                        id: id,
                        type: "m3u",
                        name: provider.displayName,
                        baseURL: nil,
                        m3uURL: Self.storeSecret(iptvProvider.m3uURL?.absoluteString,
                                                 key: Self.playlistURLKey(sourceId: id)),
                        epgURL: Self.storeSecret(iptvProvider.epgURL?.absoluteString,
                                                 key: Self.guideURLKey(sourceId: id)),
                        apiToken: nil
                    ))
                }

            case .xtream:
                if let iptvProvider = provider as? IPTVProvider, let account = iptvProvider.xtreamAccount {
                    configs.append(SourceConfiguration(
                        id: id,
                        type: "xtream",
                        name: provider.displayName,
                        baseURL: account.server.absoluteString,
                        m3uURL: nil,
                        epgURL: nil,
                        apiToken: Self.storeAPIToken(account.password, sourceId: id),
                        username: account.username
                    ))
                }

            case .tvheadend:
                if let iptvProvider = provider as? IPTVProvider, let account = iptvProvider.tvheadendAccount {
                    configs.append(SourceConfiguration(
                        id: id,
                        type: "tvheadend",
                        name: provider.displayName,
                        baseURL: account.server.absoluteString,
                        m3uURL: nil,
                        epgURL: nil,
                        apiToken: Self.storeAPIToken(account.password, sourceId: id),
                        username: account.username,
                        canRecord: iptvProvider.tvheadendCanRecord
                    ))
                }

            case .plex, .jellyfin, .emby:
                break  // Follows its server; not saved.
            }
        }

        for index in configs.indices { configs[index].owner = sourceOwners[configs[index].id] }
        if let data = try? JSONEncoder().encode(configs) {
            userDefaults.set(data, forKey: sourcesKey)
        }
        CloudSync.shared.accountsChanged()
    }

    /// Keychain account holding a source's Dispatcharr API key.
    static func apiTokenKey(sourceId: String) -> String { "liveTVSourceToken_\(sourceId)" }

    /// Puts `token` in the Keychain. Returns what the saved config must still
    /// hold: nil, unless the Keychain refused it and the key would be lost.
    private static func storeAPIToken(_ token: String?, sourceId: String) -> String? {
        storeSecret(token, key: apiTokenKey(sourceId: sourceId))
    }

    /// Puts `value` in the Keychain. Returns what the saved config must still
    /// hold: nil, unless the Keychain refused it and the value would be lost.
    private static func storeSecret(_ value: String?, key: String) -> String? {
        guard let value, !value.isEmpty else {
            KeychainHelper.delete(key)
            return nil
        }
        return KeychainHelper.set(value, forKey: key) ? nil : value
    }

    /// Keychain accounts for an M3U source's playlist and guide URLs, which
    /// often embed the provider's username and password.
    static func playlistURLKey(sourceId: String) -> String { "liveTVSourceM3U_\(sourceId)" }
    static func guideURLKey(sourceId: String) -> String { "liveTVSourceEPG_\(sourceId)" }

    /// An M3U source's id, from a hash of its playlist URL so the URL never
    /// becomes part of the channel ids saved in favorites and recents.
    static func m3uSourceId(for url: URL) -> String {
        "m3u:" + SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(8)
            .map { String(format: "%02x", $0) }.joined()
    }

    private func secureSavedM3USources() {
        guard let data = userDefaults.data(forKey: sourcesKey),
              var configs = try? JSONDecoder().decode([SourceConfiguration].self, from: data),
              Self.secureM3USources(&configs, defaults: userDefaults,
                                    channelListKeys: ["liveTVFavoriteChannelIds", "liveTVUnfavoritedChannelIds", "liveTVRecentChannelIds"]
                                        .flatMap { ViewerKeys.all($0, in: userDefaults) } + [eventSlotsKey],
                                    viewingsKey: viewingsKey),
              let encoded = try? JSONEncoder().encode(configs) else { return }
        userDefaults.set(encoded, forKey: sourcesKey)
    }

    /// Older builds keyed an M3U source by its full playlist URL and saved both
    /// URLs in plain text. Re-keys such a source (renaming its channels in
    /// every saved list, so favorites survive) and moves the URLs into the
    /// Keychain. True when `configs` changed and must be written back.
    static func secureM3USources(_ configs: inout [SourceConfiguration], defaults: UserDefaults,
                                 channelListKeys: [String], viewingsKey: String) -> Bool {
        var changed = false
        for index in configs.indices where configs[index].type == "m3u" {
            guard let m3u = configs[index].m3uURL, let url = URL(string: m3u) else { continue }
            let oldId = configs[index].id
            let newId = m3uSourceId(for: url)
            if newId != oldId {
                renameChannels(from: "m3u:\(oldId):", to: "m3u:\(newId):", defaults: defaults,
                               channelListKeys: channelListKeys, viewingsKey: viewingsKey)
                configs[index].id = newId
            }
            configs[index].m3uURL = storeSecret(m3u, key: playlistURLKey(sourceId: newId))
            configs[index].epgURL = storeSecret(configs[index].epgURL, key: guideURLKey(sourceId: newId))
            changed = true
        }
        return changed
    }

    private static func renameChannels(from oldPrefix: String, to newPrefix: String, defaults: UserDefaults,
                                       channelListKeys: [String], viewingsKey: String) {
        func rename(_ id: String) -> String {
            id.hasPrefix(oldPrefix) ? newPrefix + id.dropFirst(oldPrefix.count) : id
        }
        for key in channelListKeys {
            if let ids = defaults.stringArray(forKey: key) { defaults.set(ids.map(rename), forKey: key) }
        }
        if let data = defaults.data(forKey: viewingsKey),
           let viewings = try? JSONDecoder().decode([LiveViewing].self, from: data) {
            let renamed = viewings.map {
                LiveViewing(channelId: rename($0.channelId), at: $0.at, title: $0.title, labels: $0.labels, genre: $0.genre)
            }
            if let encoded = try? JSONEncoder().encode(renamed) { defaults.set(encoded, forKey: viewingsKey) }
        }
    }

    /// Moves API keys saved in plain text by older builds into the Keychain.
    /// True when `configs` changed and must be written back.
    static func moveAPITokensToKeychain(_ configs: inout [SourceConfiguration]) -> Bool {
        var changed = false
        for index in configs.indices where configs[index].apiToken != nil {
            configs[index].apiToken = storeAPIToken(configs[index].apiToken, sourceId: configs[index].id)
            changed = changed || configs[index].apiToken == nil
        }
        return changed
    }

    // MARK: - Legacy iOS source

    /// The single source the old iOS Live TV store kept in its own keys.
    enum LegacyIOSSource: Equatable {
        case dispatcharr(baseURL: URL, channelProfile: String?, apiToken: String?)
        case m3u(m3uURL: URL, epgURL: URL?)
    }

    private static let legacyIOSKeys = ["m3uURL", "xmltvURL", "authorizationHeader", "userAgent", "referer"]
        .map { "ios.liveTV.\($0)" }

    /// What the old iOS store left in `defaults`. A Dispatcharr playlist URL
    /// becomes a Dispatcharr source; its fetch headers have nowhere to go.
    static func legacyIOSSource(in defaults: UserDefaults) -> LegacyIOSSource? {
        func value(_ key: String) -> String? {
            defaults.string(forKey: "ios.liveTV.\(key)")?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let m3uString = value("m3uURL"), let m3uURL = URL(string: m3uString), m3uURL.host != nil else {
            return nil
        }
        if m3uURL.path.range(of: "/output/m3u", options: .caseInsensitive) != nil {
            let split = DispatcharrService.splitEndpointPath(from: m3uString)
            guard let base = URL(string: split.baseURL) else { return nil }
            return .dispatcharr(baseURL: base, channelProfile: split.channelProfile,
                                apiToken: apiKey(fromAuthorization: value("authorizationHeader")))
        }
        let epg = value("xmltvURL").flatMap { $0.isEmpty ? nil : URL(string: $0) }
        return .m3u(m3uURL: m3uURL, epgURL: epg)
    }

    /// The key in an Authorization value, without its "ApiKey", "Bearer" or "Token" scheme.
    static func apiKey(fromAuthorization header: String?) -> String? {
        guard var value = header, !value.isEmpty else { return nil }
        for scheme in ["ApiKey ", "Bearer ", "Token "] where value.lowercased().hasPrefix(scheme.lowercased()) {
            value = value.dropFirst(scheme.count).trimmingCharacters(in: .whitespaces)
            break
        }
        return value.isEmpty ? nil : value
    }

    /// Adds the source the old iOS store kept, then deletes its keys, so this
    /// runs once. The iOS app calls it at launch.
    func migrateLegacyIOSSource(defaults: UserDefaults = .standard) async {
        let source = Self.legacyIOSSource(in: defaults)
        Self.legacyIOSKeys.forEach(defaults.removeObject(forKey:))
        switch source {
        case .dispatcharr(let baseURL, let profile, let token):
            await addDispatcharrSource(baseURL: baseURL, name: "Live TV", apiToken: token, channelProfile: profile,
                                       showsChannels: true)
        case .m3u(let m3uURL, let epgURL):
            await addM3USource(m3uURL: m3uURL, epgURL: epgURL, name: "IPTV")
        case nil:
            break
        }
    }

    private var sourceInfoRun = 0

    /// Update source info for UI
    private func updateSourceInfo() async {
        sourceInfoRun += 1
        let run = sourceInfoRun
        var infos: [LiveTVSourceInfo] = []

        // One pass instead of a filter per provider: on a large lineup the
        // per-provider filter is O(providers × channels) on the main actor,
        // a second main-thread sweep right behind the channel load.
        var channelCounts: [String: Int] = [:]
        for channel in lineup {
            channelCounts[channel.sourceId, default: 0] += 1
        }

        // Probed together: a dead source's timeout no longer queues the others behind it.
        let probed = providers
        let connected = await withTaskGroup(of: (String, Bool).self) { group in
            for (id, provider) in probed {
                group.addTask { (id, await provider.isConnected) }
            }
            return await group.reduce(into: [String: Bool]()) { $0[$1.0] = $1.1 }
        }
        // A newer run supersedes this one, so a slow probe cannot overwrite fresher state.
        guard run == sourceInfoRun else { return }

        for (id, provider) in probed {
            infos.append(LiveTVSourceInfo(
                id: id,
                sourceType: provider.sourceType,
                displayName: provider.displayName,
                channelCount: channelCounts[id] ?? 0,
                isConnected: connected[id] ?? false,
                lastSync: nil,  // TODO: Track last sync time
                channelProfile: (provider as? IPTVProvider)?.channelProfile,
                showsChannels: Self.showsChannels(provider)
            ))
        }

        // A source removed while the probes above were awaited must not come back.
        sources = infos.filter { providers[$0.id] != nil }.sorted { $0.displayName < $1.displayName }
        await updateMultiviewSupport()
    }

    /// Asks each source that has channels how many streams it allows.
    private func updateMultiviewSupport() async {
        let run = sourceInfoRun
        var limits: [Int?] = []
        for source in sources where source.channelCount > 0 { limits.append(await streamLimit(ofSource: source.id)) }
        guard run == sourceInfoRun else { return }
        let allows = StreamShortage.allowsMultiview(limits: limits)
        if allows != allowsMultiview { allowsMultiview = allows }
    }

    // MARK: - Channel Loading

    /// Fetches every provider in parallel and merges one sorted lineup. Off the
    /// main actor: a 100k-channel M3U without `tvg-chno` sorts by Unicode collation.
    /// A source that fails keeps its channels from `current`. `answered` is false when none gave any.
    private nonisolated static func fetchAndMergeChannels(
        from providerEntries: [(key: String, value: any LiveTVProvider)],
        refreshing: Bool, current: @Sendable () async -> [UnifiedChannel]
    ) async -> (channels: [UnifiedChannel], errors: [String], answered: Bool) {
        var allChannels: [UnifiedChannel] = []
        var errors: [String] = []
        var failed: Set<String> = []

        await withTaskGroup(of: (String, Result<[UnifiedChannel], Error>).self) { group in
            for (id, provider) in providerEntries {
                group.addTask {
                    do {
                        let channels = refreshing
                            ? try await provider.refreshChannels()
                            : try await provider.fetchChannels()
                        return (id, .success(channels))
                    } catch {
                        return (id, .failure(error))
                    }
                }
            }

            for await (sourceId, result) in group {
                switch result {
                case .success(let channels):
                    allChannels.append(contentsOf: LiveGroupOrder.ranked(channels))
                case .failure(let error):
                    errors.append("\(sourceId): \(error.localizedDescription)")
                    failed.insert(sourceId)
                    DiagLog.error(.liveTV, "Channels failed for source \(sourceId.prefix(12)): \(DiagLog.describe(error))")
                }
            }
        }

        DiagLog.notice(.liveTV, "Channels loaded: \(allChannels.count), failed sources: \(errors.count)")
        let answered = !allChannels.isEmpty
        if !failed.isEmpty { allChannels += await current().filter { failed.contains($0.sourceId) } }
        // Sort channels by number, then name
        allChannels.sort { c1, c2 in
            if let n1 = c1.channelNumber, let n2 = c2.channelNumber {
                return n1 < n2
            } else if c1.channelNumber != nil {
                return true
            } else if c2.channelNumber != nil {
                return false
            } else {
                return c1.name < c2.name
            }
        }

        return (allChannels, errors, answered)
    }

    /// Load channels from all sources
    func loadChannels() async {
        guard !providers.isEmpty else {
            return
        }

        // Arriving on Live TV calls this from several places at once. They share
        // one load: PMS keeps working on a request the client abandons, and
        // that work slows the next one (#338).
        if let loading = channelLoad, loading.generation == providersGeneration {
            await loading.task.value
            if channelLoad?.task == loading.task { channelLoad = nil }
            return
        }
        channelLoad?.task.cancel()

        isLoadingChannels = true
        channelsError = nil

        // Snapshot providers up-front so the task body never touches the
        // @MainActor-bound dictionary.
        let providerEntries = Array(providers)

        let restoring = restoring

        // Detached, not `Task {}`: a Task created inside a @MainActor method
        // inherits MainActor isolation, which would put the merge and sort back
        // on the main thread while the home screen is still loading. Priority
        // does not change isolation, so `Task(priority:)` is not a substitute.
        // The MainActor.run below is the only main hop.
        let task = Task.detached { [providerEntries] in
            // The saved lists first: a recent one spares its source a download.
            await restoring?.value
            let merged = await Self.fetchAndMergeChannels(from: providerEntries, refreshing: false) { await self.channelsOnceRestored() }

            // A cancelled (superseded) task must NOT publish: its partial
            // results would clobber whatever the newer loadChannels wrote, and
            // that newer task owns isLoadingChannels from here on.
            guard !Task.isCancelled else { return }

            // Nothing to redraw when the sources gave what is on screen.
            let hasNewFolders = await self.noteFolders()
            if await self.lineup != merged.channels || hasNewFolders {
                await self.show(merged.channels) { !Task.isCancelled }
            }
            guard !Task.isCancelled else { return }

            await MainActor.run {
                self.isLoadingChannels = false
                if !merged.errors.isEmpty {
                    self.channelsError = merged.errors.joined(separator: "\n")
                }
                // Only a run that actually produced channels counts as fresh;
                // an all-providers-failed run must stay stale so the next
                // visit retries rather than sitting on an empty list for 30
                // minutes.
                if merged.answered {
                    self.lastChannelsLoad = Date()
                    self.showsSavedChannels = false
                    self.saveChannelsToDisk()
                }
            }

            // Not awaited: nothing reads the probe result before it publishes `sources`.
            Task { await self.updateSourceInfo() }
        }
        channelLoad = (task, providersGeneration)

        await task.value
        if channelLoad?.task == task { channelLoad = nil }
    }

    private func channelsOnceRestored() async -> [UnifiedChannel] {
        await restoring?.value
        return lineup
    }

    /// Refresh channels from all sources
    func refreshChannels() async {
        guard !providers.isEmpty else { return }

        isLoadingChannels = true
        channelsError = nil

        // Detached for the same reason as loadChannels — this one is reached
        // from a Settings action, so the freeze would be squarely on a tap.
        let providerEntries = Array(providers)
        let merged = await Task.detached { [providerEntries] in
            await Self.fetchAndMergeChannels(from: providerEntries, refreshing: true) { await self.channelsOnceRestored() }
        }.value

        await noteFolders()
        await show(merged.channels)
        if merged.answered {
            showsSavedChannels = false
            saveChannelsToDisk()
        }
        isLoadingChannels = false
        if !merged.errors.isEmpty {
            channelsError = merged.errors.joined(separator: "\n")
        }

        await updateSourceInfo()
    }

    // MARK: - EPG Loading

    /// Re-reads one source's guide from its server, past the provider's cache.
    func refreshGuide(sourceID: String) async {
        await providers[sourceID]?.discardGuideCache()
        await BackupGuideReader.shared.discardCache()
        await loadEPG(startDate: Date(), hours: Self.refreshWindowHours, force: true)
    }

    /// The same for every source, for a pull to refresh. The guide is a big download, so one just read is kept.
    func refreshGuides() async {
        for provider in providers.values { await provider.discardGuideCache(olderThan: Self.defaultMaxAge) }
        await loadEPG(startDate: Date(), hours: Self.refreshWindowHours)
    }

    /// How far before now a full EPG load keeps programmes: the live player's
    /// timeline splits a stream's rewind window at the programmes it reaches
    /// into, and those have ended (`LiveTimelineLayout.maximumLookback`).
    static let epgLookback: TimeInterval = 4 * 3_600

    /// Load EPG for the specified time range. The provider fetch also reaches
    /// back `epgLookback`; the guide drops whatever ended before its timeline.
    /// `force` (a user's refresh, or a changed backup guide) skips the wait after a failed load
    /// and never settles for a load already in flight.
    func loadEPG(startDate: Date = Date(), hours: Int = 24, force: Bool = false) async {
        // Not for the saved lineup: a source matches its guide by names only its own answer carries.
        guard !providers.isEmpty, !lineup.isEmpty, !showsSavedChannels else {
            return
        }
        if !force, epg.isEmpty || showsSavedGuide,
           Self.waitsAfterFailure(lastEPGFailure, generation: providersGeneration, now: Date()) {
            return
        }

        let endDate = Calendar.current.date(byAdding: .hour, value: hours, to: startDate) ?? startDate
        let window = DateInterval(start: startDate, end: max(startDate, endDate))

        // Same reason as loadChannels: a load in flight is waited out, never
        // abandoned, and answers this call when it covers the same window.
        while let loading = epgLoad, loading.generation == providersGeneration {
            let answers = loading.channelCount == lineup.count
                && Self.epgWindow(loading.window, covers: window)
            await loading.task.value
            if epgLoad?.task == loading.task { epgLoad = nil }
            if answers, !force { return }
        }
        epgLoad?.task.cancel()
        fillTask?.cancel()
        fillTask = nil

        isLoadingEPG = true
        epgIssues = []

        // Snapshot provider display names up-front so the task group doesn't
        // need to touch the @MainActor-bound providers dictionary after
        // suspension.
        let sourceNames: [String: String] = providers.reduce(into: [:]) { acc, entry in
            acc[entry.key] = entry.value.displayName
        }

        // Snapshot providers so we can gather XMLTV channel logos after the EPG
        // fetch without touching the @MainActor providers dictionary post-suspension.
        let providerList = Array(providers.values)
        let providersById = providers

        // Grouping has to read `channels`, so it stays here on the main actor;
        // the merge of every source's programs below does not, and is the part
        // that scales with the lineup.
        let channelsBySource = Dictionary(grouping: lineup, by: { $0.sourceId })
        let generation = providersGeneration
        let gathered = lineup
        let backupGuides = Self.guidesBesidesSources()

        // Detached for the same reason as loadChannels: `Task {}` would inherit
        // MainActor and put the EPG merge on the main thread.
        let task = Task.detached { [channelsBySource, providersById, providerList, sourceNames] in
            var allEPG: [String: [UnifiedProgram]] = [:]
            var issues: [EPGFetchIssue] = []

            // Fetch EPG from each provider
            await withTaskGroup(of: (String, Result<[String: [UnifiedProgram]], Error>).self) { group in
                for (sourceId, sourceChannels) in channelsBySource {
                    guard let provider = providersById[sourceId] else {
                        DiagLog.error(.liveTV, "Guide: no provider for source \(sourceId.prefix(12))")
                        continue
                    }

                    group.addTask {
                        do {
                            let epg = try await provider.fetchEPG(
                                for: sourceChannels,
                                startDate: min(startDate, Date().addingTimeInterval(-Self.epgLookback)),
                                endDate: endDate
                            )
                            return (sourceId, .success(epg))
                        } catch {
                            return (sourceId, .failure(error))
                        }
                    }
                }

                for await (sourceId, result) in group {
                    switch result {
                    case .success(let epg):
                        for (channelId, programs) in epg {
                            allEPG[channelId] = programs
                        }
                    case .failure(let error):
                        // A superseding loadEPG cancels this task, which
                        // surfaces as NSURLError -999 / CancellationError in
                        // the fetch. That's not a source failure — don't show
                        // it in the guide banner.
                        if error is CancellationError || (error as NSError).code == NSURLErrorCancelled {
                            continue
                        }
                        DiagLog.error(.liveTV, "Guide failed for source \(sourceId.prefix(12)): \(DiagLog.describe(error))")
                        let sourceName = sourceNames[sourceId] ?? sourceId
                        issues.append(EPGFetchIssue(
                            sourceId: sourceId,
                            sourceName: sourceName,
                            reason: Self.shortEPGFailureReason(for: error)
                        ))
                    }
                }
            }

            // The other guides can take a minute: with nothing on screen yet, show what there is.
            let own = allEPG
            await MainActor.run {
                guard !Task.isCancelled, self.epg.isEmpty, !own.isEmpty else { return }
                self.epg = own
                self.epgLoadedThrough = endDate
            }

            let filled = await Self.fillingGaps(in: allEPG, channels: gathered, backupGuides: backupGuides,
                                                from: startDate.addingTimeInterval(-Self.epgLookback), to: endDate)
            allEPG = filled.guide
            // A source with no guide of its own is no problem once another guide covers it.
            let covered = Set(gathered.lazy.filter { allEPG[$0.id] != nil }.map(\.sourceId))
            issues = issues.filter { !covered.contains($0.sourceId) } + filled.issues

            // Gather channel logos discovered in the XMLTV data so the guide can
            // show channel artwork even when the M3U had no `tvg-logo`.
            var xmltvLogos: [String: URL] = [:]
            for provider in providerList {
                let logos = await provider.channelLogosFromEPG()
                xmltvLogos.merge(logos) { existing, _ in existing }
            }

            // A cancelled (superseded) task must NOT publish: its empty/partial
            // results would clobber whatever the newer loadEPG task wrote.
            guard !Task.isCancelled else { return }

            DiagLog.notice(.liveTV, "Guide loaded: \(allEPG.count) channels, \(allEPG.values.reduce(0) { $0 + $1.count }) programs, issues: \(issues.count)")
            let finalEPG = allEPG
            let finalIssues = issues
            let finalLogos = xmltvLogos
            await MainActor.run {
                self.isLoadingEPG = false
                self.epgIssues = finalIssues
                // Every source failed: the saved guide is better than none.
                if !(self.showsSavedGuide && finalEPG.isEmpty && !finalIssues.isEmpty) {
                    self.epg = finalEPG
                    self.epgLoadedThrough = endDate
                    self.showsSavedGuide = false
                }
                self.applyXMLTVChannelLogos(finalLogos)
                self.lastEPGFailure = finalEPG.isEmpty && !finalIssues.isEmpty ? (Date(), generation) : nil
                // See the note in loadChannels: an empty grid is not "fresh".
                if !finalEPG.isEmpty {
                    self.lastEPGLoad = Date()
                    self.lastFullEPGLoad = Date()
                    self.saveGuideToDisk()
                }
            }
        }

        epgLoad = (task, providersGeneration, lineup.count, window)

        await task.value
        if epgLoad?.task == task { epgLoad = nil }
        readNewCountries()
        fillGuide()
        if !epg.isEmpty { keepGuideFresh() }
    }

    /// The guides read on top of the sources' own: the user's, then the free ones.
    private static func guidesBesidesSources() -> [BackupGuide] {
        let added = BackupGuideList.shared.guides
        return added + FreeGuides.guides(besides: added)
    }

    /// To call as a channel appears on screen: its country's free guide is read if it was not yet.
    func channelAppeared(_ channel: UnifiedChannel) {
        guard FreeGuides.isEnabled else { return }
        guideCountries.appeared(channel)
    }

    /// Completes the guide on screen with the free guides of `newCountries`, leaving the others alone.
    /// A load under way started without them: it calls this again once done.
    private func readNewCountries() {
        guard countriesTask == nil, !newCountries.isEmpty, !isLoadingEPG, !showsSavedGuide, let end = epgLoadedThrough else { return }
        let countries = newCountries, start = Date().addingTimeInterval(-Self.epgLookback)
        newCountries = []
        countriesTask = Task { [weak self] in
            guard let self else { return }
            let base = epg, gathered = lineup, generation = epgGeneration, guides = FreeGuides.world(of: Array(countries))
            let filled = await Task.detached(priority: .utility) {
                await Self.fillingGaps(in: base, channels: gathered, backupGuides: guides, from: start, to: end).guide
            }.value
            countriesTask = nil
            if generation == epgGeneration {
                epg = filled
            } else {
                // Another part of the guide landed meanwhile. The files are read by now, so again is quick.
                newCountries.formUnion(countries)
            }
            readNewCountries()
        }
    }

    /// Fills what the sources left empty: first from the same station elsewhere in the lineup,
    /// then from the backup guides.
    private nonisolated static func fillingGaps(
        in guide: [String: [UnifiedProgram]], channels: [UnifiedChannel], backupGuides: [BackupGuide],
        from start: Date, to end: Date
    ) async -> (guide: [String: [UnifiedProgram]], issues: [EPGFetchIssue]) {
        var filled = GuideGaps.sharingBetweenSameStations(guide, channels: channels)
        guard !backupGuides.isEmpty else { return (filled, []) }
        let freeComeFirst = FreeGuides.comeFirst
        let fillable = GuideGaps.fillable(channels), upcoming = max(start, Date())
        let needing = fillable.filter {
            freeComeFirst || GuideBlend.isThin(filled[$0.id] ?? [], on: $0, from: upcoming, to: end)
        }
        let reading = await BackupGuideReader.shared.read(backupGuides, for: fillable, needing: Set(needing.map(\.id)), from: start, to: end)
        for channel in needing {
            guard let other = reading.listings[channel.id] else { continue }
            let own = filled[channel.id] ?? []
            filled[channel.id] = freeComeFirst ? GuideBlend.blending(other, with: own, on: channel)
                : GuideBlend.blending(own, with: other, on: channel)
        }
        let issues = reading.failures.compactMap { failure -> EPGFetchIssue? in
            DiagLog.error(.liveTV, "Backup guide failed: \(DiagLog.describe(failure.error))")
            // Nobody asked for a free guide by name: without it, the sources' own guide shows.
            guard failure.guide.country == nil else { return nil }
            return EPGFetchIssue(sourceId: failure.guide.id, sourceName: failure.guide.name,
                                 reason: shortEPGFailureReason(for: failure.error))
        }
        return (filled, issues)
    }

    /// Adds or removes a backup guide, then reloads the guide with it.
    func addBackupGuide(_ guide: BackupGuide) async {
        BackupGuideList.shared.add(guide)
        CloudSync.shared.accountsChanged()
        await reloadBackupGuides()
    }

    func removeBackupGuide(_ guide: BackupGuide) async {
        // Like a favorite, not a sign-in: removed here means removed on every device.
        CloudSync.shared.signedOut(accountID: BackupGuideList.syncID(for: guide), identity: nil, scope: .everywhere)
        BackupGuideList.shared.remove(guide)
        await reloadBackupGuides()
    }

    func reloadBackupGuides() async {
        await BackupGuideReader.shared.discardCache()
        await loadEPG(startDate: Date(), hours: Self.refreshWindowHours, force: true)
    }

    /// Whether a guide load for `loading` answers a request for `requested`.
    /// An hour of slack: callers arriving together read "now" at different
    /// moments, and the guide rounds its start down to the half hour.
    nonisolated static func epgWindow(_ loading: DateInterval, covers requested: DateInterval) -> Bool {
        loading.start <= requested.start.addingTimeInterval(3600)
            && loading.end >= requested.end.addingTimeInterval(-3600)
    }

    /// Extends the loaded window by one fill chunk. False when there is
    /// nothing left to fetch, no source answered, or a full load replaced the grid.
    private func extendEPG() async -> Bool {
        guard !isLoadingEPG, !showsSavedGuide, let from = epgLoadedThrough else { return false }
        let horizon = Self.fillHorizonHours(liveTVScreenSeen: liveTVScreenSeen)
        let ceiling = Date().addingTimeInterval(Double(horizon) * 3600)
        let to = min(from.addingTimeInterval(Double(fillStepHours) * 3600), ceiling)
        // An hour's minimum, so the moving ceiling doesn't buy a request per tick.
        guard to.timeIntervalSince(from) >= 3600, await mergeEPG(from: from, to: to),
              epgLoadedThrough == from, !Task.isCancelled
        else { return false }
        epgLoadedThrough = to
        return true
    }

    /// Fetches `from..<to` from every source and replaces that range of `epg`
    /// with it. Channels a source returned nothing for keep what they had.
    /// False when every source failed or a full load started meanwhile.
    private func mergeEPG(from: Date, to: Date) async -> Bool {
        guard !providers.isEmpty, !lineup.isEmpty else { return false }
        let channelsBySource = Dictionary(grouping: lineup, by: { $0.sourceId })

        var newEPG: [String: [UnifiedProgram]] = [:]
        var answered = 0

        await withTaskGroup(of: [String: [UnifiedProgram]]?.self) { group in
            for (sourceId, sourceChannels) in channelsBySource {
                guard let provider = providers[sourceId] else { continue }
                group.addTask {
                    try? await provider.fetchEPG(for: sourceChannels, startDate: from, endDate: to)
                }
            }
            for await result in group {
                guard let result else { continue }
                answered += 1
                newEPG.merge(result) { _, new in new }
            }
        }
        guard !isLoadingEPG, !Task.isCancelled else { return false }
        // A big lineup's merge held the main actor for most of a second per chunk: build it
        // off it, and merge again in place only if another write landed meanwhile.
        let base = epg, answers = newEPG, generation = epgGeneration
        let gathered = lineup, backupGuides = Self.guidesBesidesSources()
        let (incoming, merged) = await Task.detached(priority: .utility) {
            let incoming = await Self.fillingGaps(in: answers, channels: gathered, backupGuides: backupGuides,
                                                  from: from, to: to).guide
            return (incoming, Self.merging(incoming, into: base, from: from, to: to))
        }.value
        guard !isLoadingEPG, !Task.isCancelled else { return false }
        // No banner on failure: the guide already on screen stays usable.
        epg = generation == epgGeneration ? merged : Self.merging(incoming, into: epg, from: from, to: to)
        return answered > 0
    }

    /// `incoming` replaces each of its channels' programmes overlapping
    /// `from..<to`; everything outside that range stays.
    nonisolated static func merging(_ incoming: [String: [UnifiedProgram]],
                                    into epg: [String: [UnifiedProgram]],
                                    from: Date, to: Date) -> [String: [UnifiedProgram]] {
        var merged = epg
        for (channelId, programs) in incoming {
            let kept = (merged[channelId] ?? []).filter { $0.endTime <= from || $0.startTime >= to }
            let ids = Set(programs.map(\.id))
            merged[channelId] = (kept.filter { !ids.contains($0.id) } + programs)
                .sorted { $0.startTime < $1.startTime }
        }
        return merged
    }

    /// Fills in channel artwork from XMLTV `<channel><icon>` logos for any
    /// channel that didn't get a logo from its M3U `tvg-logo`.
    private func applyXMLTVChannelLogos(_ logos: [String: URL]) {
        guard !logos.isEmpty else { return }
        var didChange = false
        let updated = lineup.map { channel -> UnifiedChannel in
            guard channel.logoURL == nil, let logo = logos[channel.id] else { return channel }
            didChange = true
            return channel.withLogo(logo)
        }
        if didChange { lineup = updated }
    }

    /// Converts a thrown EPG fetch error into a short, user-readable phrase
    /// for the guide banner. Keep these deliberately concrete — "EPG server
    /// returned HTTP 404" tells the user where to look, whereas the raw
    /// `error.localizedDescription` is often opaque.
    nonisolated static func shortEPGFailureReason(for error: Error) -> String {
        if let xmltv = error as? XMLTVParseError {
            switch xmltv {
            case .httpError(let code):
                return String(localized: "EPG server returned HTTP \(code)")
            case .parseFailed, .notXML:
                return String(localized: "EPG data could not be parsed")
            case .tooLarge:
                return String(localized: "EPG data is too large")
            }
        }

        if error is BoundedDownload.TooLarge { return String(localized: "EPG data is too large") }

        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorCancelled:
                return String(localized: "EPG request cancelled")
            case NSURLErrorTimedOut:
                return String(localized: "EPG server didn't respond in time")
            case NSURLErrorCannotFindHost:
                return String(localized: "EPG server hostname could not be resolved")
            case NSURLErrorCannotConnectToHost:
                return String(localized: "Could not connect to EPG server")
            case NSURLErrorNetworkConnectionLost:
                return String(localized: "Network connection was lost")
            case NSURLErrorDNSLookupFailed:
                return String(localized: "DNS lookup failed for EPG server")
            case NSURLErrorNotConnectedToInternet:
                return String(localized: "Not connected to the internet")
            case NSURLErrorBadServerResponse:
                return String(localized: "EPG server returned invalid data")
            case NSURLErrorSecureConnectionFailed,
                 NSURLErrorServerCertificateHasBadDate,
                 NSURLErrorServerCertificateUntrusted,
                 NSURLErrorServerCertificateHasUnknownRoot,
                 NSURLErrorServerCertificateNotYetValid:
                return String(localized: "EPG server TLS certificate issue")
            case NSURLErrorClientCertificateRejected,
                 NSURLErrorClientCertificateRequired:
                return String(localized: "EPG server requires a client certificate")
            default:
                break
            }
        }

        return error.localizedDescription
    }

    // MARK: - Background Preloading

    /// Start background preloading of channels and EPG data with low priority.
    /// Call this at app startup to have data ready when user visits Live TV.
    func startBackgroundPreload() {
        // Cancel any existing preload
        backgroundPreloadTask?.cancel()

        backgroundPreloadTask = Task(priority: .background) {

            // Let Home settle first, for longer when the saved lineup already shows.
            await restoring?.value
            try? await Task.sleep(for: .seconds(showsSavedChannels ? 10 : 2))

            guard !Task.isCancelled else { return }

            // Only preload if we have sources configured
            guard hasConfiguredSources else {
                return
            }

            // Load channels first (if not already loaded)
            if (lineup.isEmpty || showsSavedChannels) && !isLoadingChannels {
                await loadChannels()
            }

            guard !Task.isCancelled else { return }

            // Then load EPG (if not already loaded)
            if (epg.isEmpty || showsSavedGuide) && !isLoadingEPG && !lineup.isEmpty {
                await loadEPG(startDate: Date(), hours: 6)
            }
        }
    }

    /// Elevate preload priority when user is about to view Live TV.
    /// If data is already loaded, this does nothing. Otherwise it cancels
    /// background task and starts high priority load.
    func elevatePreloadPriority() async {
        // First Live TV screen of the session: fetch the far days too.
        if !liveTVScreenSeen {
            liveTVScreenSeen = true
            fillGuide()
        }

        // If already loaded, nothing to do
        guard epg.isEmpty || showsSavedGuide || showsSavedChannels else {
            return
        }

        // Cancel background task
        backgroundPreloadTask?.cancel()
        backgroundPreloadTask = nil

        // Load with default (high) priority. Over a saved lineup this joins a load already running.
        if showsSavedChannels || (lineup.isEmpty && !isLoadingChannels) {
            await loadChannels()
        }

        if (epg.isEmpty || showsSavedGuide) && !isLoadingEPG && !lineup.isEmpty {
            await loadEPG(startDate: Date(), hours: 6)
        }
    }

    // MARK: - Program Helpers

    /// Get the current program for a channel
    func getCurrentProgram(for channel: UnifiedChannel) -> UnifiedProgram? {
        guard let programs = epg[channel.id] else { return nil }
        let now = Date()
        return programs.first { $0.startTime <= now && $0.endTime > now }
    }

    /// The programme airing on `channel` at `date`. A timeshifted viewer is
    /// watching the past, so "current" is the programme at the playhead, not
    /// at the wall clock.
    func program(for channel: UnifiedChannel, at date: Date) -> UnifiedProgram? {
        epg[channel.id]?.first { $0.startTime <= date && $0.endTime > date }
    }

    /// Get the next program for a channel
    func getNextProgram(for channel: UnifiedChannel) -> UnifiedProgram? {
        guard let programs = epg[channel.id] else { return nil }
        let now = Date()
        return programs.first { $0.startTime > now }
    }

    /// Get programs for a channel within a time range
    func getPrograms(for channel: UnifiedChannel, startDate: Date, endDate: Date) -> [UnifiedProgram] {
        guard let programs = epg[channel.id] else { return [] }
        return programs.filter { $0.endTime > startDate && $0.startTime < endDate }
    }

    /// What the guide still lists of a channel's past and the channel kept, newest first.
    func endedPrograms(on channel: UnifiedChannel, now: Date = Date()) -> [UnifiedProgram] {
        guard let archive = channel.archive else { return [] }
        return (epg[channel.id] ?? [])
            .filter { $0.endTime <= now && !$0.id.contains(":placeholder:") && archive.covers($0.startTime, now: now) }
            .sorted { $0.startTime > $1.startTime }
    }

    // MARK: - DVR

    /// Upcoming and in-progress recordings across every source that records.
    /// Drives the guide's recording marks and the Recordings page; refreshed
    /// when a Live TV surface appears and after every change made here.
    @Published private(set) var scheduledRecordings: [LiveTVScheduledRecording] = []
    /// Why the recordings shown may be out of date: a source didn't answer.
    @Published private(set) var recordingsIssue: String?
    private(set) var recordingsCheckedAt = Date.distantPast
    /// Recordings the viewer chose to put at risk, so they are asked once (`recordingAtRisk`).
    var recordingsPutAtRisk: Set<String> = []

    private func recordingProvider(for sourceId: String) -> (any LiveTVRecordingProvider)? {
        providers[sourceId].flatMap(Self.recorder)
    }

    /// `provider` as a recorder, when it records. Every IPTV source has the
    /// recording methods (Dispatcharr and plain M3U share a type), but only
    /// Dispatcharr with an API key can use them; Jellyfin needs the user's right.
    private static func recorder(_ provider: any LiveTVProvider) -> (any LiveTVRecordingProvider)? {
        guard let recorder = provider as? any LiveTVRecordingProvider, recorder.supportsRecording else { return nil }
        return recorder
    }

    private var recordingProviders: [any LiveTVRecordingProvider] {
        providers.values.compactMap(Self.recorder)
    }

    /// Whether any configured source can record at all.
    var hasRecordingSources: Bool {
        !recordingProviders.isEmpty
    }

    /// The Dispatcharr server that records the channels of other sources.
    var sharedRecorder: IPTVProvider? {
        providers.values.lazy.compactMap { $0 as? IPTVProvider }.filter(\.isRecorderOnly).min { $0.sourceId < $1.sourceId }
    }

    /// What records `channel`: its own source, or else the shared recorder for a channel both know.
    private func recorder(for channel: UnifiedChannel) -> (any LiveTVRecordingProvider)? {
        recordingProvider(for: channel.sourceId) ?? (channel.xtreamStreamId == nil ? nil : sharedRecorder)
    }

    /// Whether `program` can be recorded or, with nil, `channel` from now on, which only Dispatcharr does.
    func canRecord(_ program: UnifiedProgram?, on channel: UnifiedChannel) -> Bool {
        guard let recorder = recorder(for: channel) else { return false }
        guard let program else { return recorder.sourceType == .dispatcharr }
        return program.endTime > Date()
    }

    /// The ways to record `program` or, with nil, `channel` from now on.
    func recordOptions(for program: UnifiedProgram?, on channel: UnifiedChannel) async throws -> [LiveTVRecordOption] {
        guard let provider = recorder(for: channel) else { throw LiveTVRecordingError.notSupported }
        guard let program else { return Self.durationOptions }
        return try await provider.recordOptions(for: program, on: channel)
    }

    func record(_ option: LiveTVRecordOption, program: UnifiedProgram?, on channel: UnifiedChannel) async throws {
        guard let provider = recorder(for: channel) else { throw LiveTVRecordingError.notSupported }
        if let program {
            try await provider.record(option, program: program, on: channel)
        } else if let provider = provider as? IPTVProvider, let minutes = Int(option.payload) {
            try await provider.record(channel, minutes: minutes)
        } else {
            throw LiveTVRecordingError.notSupported
        }
        await refreshScheduledRecordings()
    }

    /// The live recording (scheduled or in progress) that covers `program`.
    func activeRecording(for program: UnifiedProgram) -> LiveTVScheduledRecording? {
        Self.activeRecording(for: program, in: scheduledRecordings)
    }

    nonisolated static func activeRecording(for program: UnifiedProgram,
                                in recordings: [LiveTVScheduledRecording]) -> LiveTVScheduledRecording? {
        recordings.first { $0.isActive && $0.covers(program) }
    }

    /// The recording of `program` or, with nil, the one `channel` is being recorded by now.
    func activeRecording(for program: UnifiedProgram?, on channel: UnifiedChannel) -> LiveTVScheduledRecording? {
        if let program { return activeRecording(for: program) }
        return scheduledRecordings.first { $0.channelId == channel.id && $0.isRunning() }
    }

    /// Ids of the guide programmes set to record, for the guide's marks. Only
    /// the channels a recording names are looked at, so this stays cheap on
    /// a large lineup.
    func recordingProgramIds(in guide: [String: [UnifiedProgram]]) -> Set<String> {
        let active = scheduledRecordings.filter(\.isActive)
        guard !active.isEmpty else { return [] }
        var ids = Set<String>()
        for (channelId, recordings) in Dictionary(grouping: active, by: { $0.channelId ?? "" })
        where !channelId.isEmpty {
            for program in guide[channelId] ?? [] where recordings.contains(where: { $0.covers(program) }) {
                ids.insert(program.id)
            }
        }
        return ids
    }

    func refreshScheduledRecordings() async {
        let recorders = recordingProviders
        guard !recorders.isEmpty else {
            if !scheduledRecordings.isEmpty { scheduledRecordings = [] }
            if recordingsIssue != nil { recordingsIssue = nil }
            return
        }
        var all: [LiveTVScheduledRecording] = []
        var issue: String?
        await withTaskGroup(of: (String, Result<[LiveTVScheduledRecording], any Error>).self) { group in
            for provider in recorders {
                group.addTask { (provider.sourceId, await Result { try await provider.scheduledRecordings() }) }
            }
            for await (sourceId, answer) in group {
                switch answer {
                case .success(let recordings): all += recordings
                case .failure(let error):
                    // One that doesn't answer keeps what it last said, and blanks nobody else's.
                    all += scheduledRecordings.filter { $0.sourceId == sourceId }
                    if !isCancellationError(error) { issue = error.localizedDescription }
                }
            }
        }
        all = namingChannels(all).sorted { $0.startTime < $1.startTime }
        if all != scheduledRecordings { scheduledRecordings = all }
        if issue != recordingsIssue { recordingsIssue = issue }
        recordingsCheckedAt = Date()
    }

    /// Ties the recordings made on Dispatcharr's own page to the channels of the lineup, by the subscription's stream id.
    private func namingChannels(_ recordings: [LiveTVScheduledRecording]) -> [LiveTVScheduledRecording] {
        let wanted = Set(recordings.lazy.filter { $0.isActive && $0.channelId == nil }.compactMap(\.xtreamStreamId))
        guard !wanted.isEmpty else { return recordings }
        var ids: [Int: String] = [:]
        for channel in lineup {
            if let stream = channel.xtreamStreamId, wanted.contains(stream), ids[stream] == nil { ids[stream] = channel.id }
        }
        return recordings.map { recording in
            var recording = recording
            if recording.channelId == nil { recording.channelId = recording.xtreamStreamId.flatMap { ids[$0] } }
            return recording
        }
    }

    func cancel(_ recording: LiveTVScheduledRecording) async throws {
        guard let provider = recordingProvider(for: recording.sourceId) else {
            throw LiveTVRecordingError.notSupported
        }
        try await provider.cancel(recording)
        await refreshScheduledRecordings()
    }

    /// What the servers have finished recording and can play, newest first.
    var finishedRecordings: [LiveTVScheduledRecording] {
        scheduledRecordings.filter { $0.finished != nil }.sorted { $0.startTime > $1.startTime }
    }

    /// The file of a finished recording, with the headers it needs. It comes from the server's disk, so it takes no stream
    /// of the subscription.
    func recordedFile(_ id: String, on sourceId: String) async -> URLRequest? {
        await (providers[sourceId] as? IPTVProvider)?.recordedFile(id)
    }

    func recordedLength(of recording: LiveTVScheduledRecording) async -> TimeInterval? {
        await (providers[recording.sourceId] as? IPTVProvider)?.recordedLength(of: recording)
    }

    /// Every standing rule, across sources.
    func recordingRules() async -> [LiveTVRecordingRule] {
        var rules: [LiveTVRecordingRule] = []
        for provider in recordingProviders {
            if let sourceRules = try? await provider.recordingRules() {
                rules.append(contentsOf: sourceRules)
            }
        }
        return rules
    }

    /// Cancel the series rule that made `recording`.
    func cancelSeries(of recording: LiveTVScheduledRecording) async throws {
        guard let ruleId = recording.ruleId,
              let provider = recordingProvider(for: recording.sourceId) else {
            throw LiveTVRecordingError.notSupported
        }
        try await provider.delete(LiveTVRecordingRule(id: ruleId, sourceId: recording.sourceId,
                                                      title: recording.title, detail: nil))
        await refreshScheduledRecordings()
    }

    func delete(_ rule: LiveTVRecordingRule) async throws {
        guard let provider = recordingProvider(for: rule.sourceId) else {
            throw LiveTVRecordingError.notSupported
        }
        try await provider.delete(rule)
        await refreshScheduledRecordings()
    }

    // MARK: - Favorites

    func toggleFavorite(_ channel: UnifiedChannel) {
        if isFavorite(channel) {
            favoriteIds.removeAll { $0 == channel.id }
            if channel.isFavourite { unfavoritedIds.insert(channel.id) }
        } else {
            favoriteIds.append(channel.id)
            unfavoritedIds.remove(channel.id)
        }
    }

    func isFavorite(_ channel: UnifiedChannel) -> Bool {
        favoriteIds.contains(channel.id) || (channel.isFavourite && !unfavoritedIds.contains(channel.id))
    }

    /// Moves a favorite one place earlier or later.
    func moveFavorite(_ channelId: String, up: Bool) {
        guard let index = favoriteIds.firstIndex(of: channelId) else { return }
        let target = up ? index - 1 : index + 1
        guard favoriteIds.indices.contains(target) else { return }
        favoriteIds.swapAt(index, target)
    }

    /// List-style reorder. Offsets index the favorites whose channel is loaded,
    /// which is what a reorder list shows (`favoriteIds` mapped through `channels`).
    func moveFavorites(fromOffsets source: IndexSet, toOffset destination: Int) {
        favoriteIds = Self.moving(favoriteIds, shown: Set(channels.map(\.id)),
                                  fromOffsets: source, toOffset: destination)
    }

    /// `ids` with the shown ones reordered; ids not shown keep their slots.
    static func moving(_ ids: [String], shown: Set<String>,
                       fromOffsets source: IndexSet, toOffset destination: Int) -> [String] {
        let slots = ids.indices.filter { shown.contains(ids[$0]) }
        let visible = slots.map { ids[$0] }
        guard source.allSatisfy(visible.indices.contains), (0...visible.count).contains(destination) else { return ids }
        var reordered = visible.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        reordered.insert(contentsOf: source.map { visible[$0] },
                         at: destination - source.count(in: 0..<destination))
        var result = ids
        for (slot, id) in zip(slots, reordered) { result[slot] = id }
        return result
    }

    /// The favorites among `channels`, in order.
    func favorites(in channels: [UnifiedChannel]) -> [UnifiedChannel] {
        Self.favorites(in: channels, order: favoriteIds, unfavorited: unfavoritedIds)
    }

    /// Rivulet's favorites in the viewer's order, then any the source marks
    /// (Plex account favorites) in the source's order, less those removed here.
    nonisolated static func favorites(in channels: [UnifiedChannel], order: [String],
                          unfavorited: Set<String> = []) -> [UnifiedChannel] {
        let position = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        // Typed key: the inline tuple comparison times out Xcode 26.3's type checker.
        let key = { (channel: UnifiedChannel) -> (Int, Int, ChannelNumber) in
            (position[channel.id] ?? .max, channel.favouriteRank ?? .max, channel.channelNumber ?? .max)
        }
        return channels
            .filter { position[$0.id] != nil || ($0.isFavourite && !unfavorited.contains($0.id)) }
            .sorted { key($0) < key($1) }
    }

    /// Off the main actor: two regexes per programme held it for seconds on a big lineup.
    private func rememberEventSlots() {
        let epg = epg, known = eventSlotIds
        Task { [weak self] in
            let seen = await Task.detached(priority: .utility) { Self.eventSlotChannels(in: epg, excluding: known) }.value
            guard let self, !seen.isEmpty else { return }
            eventSlotIds.formUnion(seen)
            Self.saveEventSlots(eventSlotIds, to: eventSlotsFile)
        }
    }

    /// A file, because a big lineup's ids pass the size at which tvOS kills the app
    /// for writing UserDefaults. Older builds' list moves over once.
    nonisolated static func loadEventSlots(from file: URL, migrating defaults: UserDefaults, key: String) -> Set<String> {
        var ids = (try? JSONDecoder().decode(Set<String>.self, from: Data(contentsOf: file))) ?? []
        if let old = defaults.stringArray(forKey: key) {
            ids.formUnion(old)
            defaults.removeObject(forKey: key)
            saveEventSlots(ids, to: file)
        }
        return ids
    }

    nonisolated static func saveEventSlots(_ ids: Set<String>, to file: URL) {
        try? JSONEncoder().encode(ids).write(to: file, options: .atomic)
    }

    nonisolated static func eventSlotChannels(in epg: [String: [UnifiedProgram]], excluding known: Set<String>) -> [String] {
        epg.compactMap { id, programs in
            known.contains(id) ? nil : programs.contains { $0.isPregameBlock || $0.isEmptySlot } ? id : nil
        }
    }

    /// Someone else is here: the sources that are theirs, and what they keep of them.
    func personChanged() {
        plexContentTokenChanged()
        IPTVLibraries.shared.personChanged()
        loadPersonal()
    }

    /// What the person now here keeps of Live TV.
    func loadPersonal() {
        loadFavorites()
        recentChannelIds = userDefaults.stringArray(forKey: recentsKey) ?? []
        viewings = userDefaults.data(forKey: viewingsKey)
            .flatMap { try? JSONDecoder().decode([LiveViewing].self, from: $0) } ?? []
    }

    private func loadFavorites() {
        isLoadingFavorites = true
        defer { isLoadingFavorites = false }
        favoriteIds = userDefaults.stringArray(forKey: favoritesKey) ?? []
        unfavoritedIds = Set(userDefaults.stringArray(forKey: unfavoritedKey) ?? [])
    }

    private func saveFavorites() {
        userDefaults.set(favoriteIds, forKey: favoritesKey)
    }

    /// iCloud changed these keys under us: reread what is cached.
    func syncedPreferencesChanged(_ keys: Set<String>) {
        if keys.contains(favoritesKey) || keys.contains(unfavoritedKey) { loadFavorites() }
        if keys.contains(Self.hiddenPlexServersKey) { plexContentTokenChanged() }
    }

    // MARK: - Recently watched

    /// `channel` started playing, full screen or in multiview: it heads
    /// Recently Watched now, and For You learns from it once it has played a
    /// minute, so channel surfing teaches nothing. Cancel the returned task
    /// when it stops playing.
    func beganWatching(_ channel: UnifiedChannel) -> Task<Void, Never> {
        noteWatched(channel)
        playingHere[channel.sourceId, default: 0] += 1
        return Task { [weak self] in
            defer { self?.stoppedPlaying(channel.sourceId) }
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            self?.recordViewing(channel)
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        }
    }

    private func noteWatched(_ channel: UnifiedChannel) {
        var ids = recentChannelIds.filter { $0 != channel.id }
        ids.insert(channel.id, at: 0)
        recentChannelIds = Array(ids.prefix(12))
        userDefaults.set(recentChannelIds, forKey: recentsKey)
    }

    /// Learns from `channel`'s programme right now.
    private func recordViewing(_ channel: UnifiedChannel) {
        let program = getCurrentProgram(for: channel).flatMap { $0.id.contains(":placeholder:") ? nil : $0 }
        viewings.append(LiveViewing(
            channelId: channel.id, at: Date(), title: program?.title,
            labels: LiveGenre.specificLabels(of: program).sorted(),
            genre: LiveGenre.of(channel, airing: program, guide: epg[channel.id] ?? [])?.rawValue))
        viewings = Array(viewings.suffix(300))
        if let data = try? JSONEncoder().encode(viewings) {
            userDefaults.set(data, forKey: viewingsKey)
        }
    }

    // MARK: - Stream URL

    /// The Dispatcharr server behind a channel and its proxy channel uuid, for
    /// stream switching. nil for any other source and for Xtream-form URLs.
    func dispatcharrChannel(for channel: UnifiedChannel) -> (service: DispatcharrService, uuid: String)? {
        guard let service = (providers[channel.sourceId] as? IPTVProvider)?.dispatcharrService,
              service.apiToken != nil,
              let uuid = channel.streamURL.flatMap(DispatcharrService.channelUUID(fromStreamURL:))
        else { return nil }
        return (service, uuid)
    }

    /// Resolve a PLAYABLE stream URL, performing any provider-side session
    /// setup first (Plex cloud-EPG/DVB channels need a tune before the
    /// transcoder will serve them).
    func resolveStreamURL(for channel: UnifiedChannel) async throws -> URL? {
        guard let provider = providers[channel.sourceId] else {
            return channel.streamURL
        }
        return try await provider.resolveStreamURL(for: channel)
    }
}
