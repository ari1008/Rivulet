// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import Foundation
import Network

/// Downloads for offline playback: the records, server conversions, transfers and files.
/// Records are the source of truth; URLSession tasks are matched to them by id.
@MainActor
final class DownloadCenter: ObservableObject {
    static let shared = DownloadCenter()
    static let qualityKey = "downloadQuality"
    /// Deletes an episode's download once it is watched. Off until the user turns it on.
    static let deleteWatchedKey = "downloadDeleteWatchedEpisodes"
    /// Original, then the converted sizes a phone can use.
    static let qualityChoices: [StreamingQuality] =
        [.original] + [8000, 4000, 2000, 1500, 720].compactMap(QualityStep.step(kbps:)).map { .step($0) }

    /// How many of a show's next episodes one tap may download.
    static let nextEpisodeChoices = [3, 5, 10]

    /// Every profile's and server's downloads; views use `visibleRecords`.
    @Published var records: [DownloadRecord] = []
    /// Playlists downloaded as a whole (see `DownloadCenter+Music`).
    @Published var musicPlaylists: [RememberedPlaylist] = []

    private let transfer = DownloadTransfer.shared
    let network = PlexNetworkManager.shared
    private let auth = PlexAuthManager.shared
    let registry = MediaProviderRegistry.shared
    let probe = URLSession(configuration: .ephemeral, delegate: PlexCertificateDelegate(), delegateQueue: nil)
    static let directory = DownloadTransfer.directory
    private static let manifestURL = directory.appending(path: "manifest.json")
    static let playlistsURL = directory.appending(path: "music-playlists.json")
    private static let removalsURL = directory.appending(path: "pending-removals.json")
    private static let serverIDKey = "downloadsServerID"

    /// A server queue item whose download is gone, deleted once that server is reachable.
    private nonisolated struct PendingRemoval: Codable, Equatable {
        var serverID: String
        var itemID: Int
        /// A conversion job on a server beside Plex; `serverID` is then its provider id and `itemID` unused.
        var jobID: String?
    }

    /// Record id to the task carrying it; events from any other task are stale.
    private var activeTasks: [String: Int] = [:]
    /// Tasks the app cancelled; events they already posted are stale.
    private var retiredTasks = Set<Int>()
    private var pendingRemovals: [PendingRemoval] = []
    private let pathMonitor = NWPathMonitor()
    private var busy = Set<String>()
    private var authRetried = Set<String>()
    private var queueIDs: [String: Int] = [:]
    /// When each conversion beside Plex was last asked about; a whole show can be waiting at once.
    private var conversionPolls: [String: Date] = [:]
    /// IPTV downloads a panel refused.
    private var refusals: [String: RefusalPace] = [:]
    private let line = SubscriptionLine.shared
    private static let conversionPollInterval: TimeInterval = 15
    private var ticker: Task<Void, Never>?
    private var reconciled = false
    /// False when the manifest was there but unreadable at launch: then its records are unknown.
    var manifestReadable = true
    private var cancellables = Set<AnyCancellable>()
    /// The current server's machine id, kept across launches for offline use.
    private(set) var currentServerID: String? {
        didSet { UserDefaults.standard.set(currentServerID, forKey: Self.serverIDKey) }
    }

    private init() {
        currentServerID = UserDefaults.standard.string(forKey: Self.serverIDKey)
        loadManifest()

        NotificationCenter.default.publisher(for: HostPlatform.willEnterForeground)
            .sink { [weak self] _ in Task {
                guard let self else { return }
                // A manifest that could not be read at launch gets another try.
                if !self.manifestReadable {
                    self.loadManifest()
                    self.start()
                }
                await self.serverChanged()
            } }
            .store(in: &cancellables)
        // willSet: the new URL is in place once the Task runs.
        auth.$selectedServerURL.dropFirst().removeDuplicates()
            .sink { [weak self] _ in Task { await self?.serverChanged() } }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .map { _ in UserDefaults.standard.bool(forKey: DownloadTransfer.cellularKey) }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in Task { @MainActor in await self?.networkChanged(away: NetworkPathMonitor.shared.isAwayPath) } }
            .store(in: &cancellables)
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let away = NetworkPathMonitor.isAway(path)
            Task { @MainActor in await self?.networkChanged(away: away) }
        }
        AdultLock.shared.$shield.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
                self?.markAdults()
            }
            .store(in: &cancellables)
        line.giveUp = { [weak self] in await self?.giveUpTheLine() ?? false }
        line.isLent = { [weak self] in self?.activeTasks.keys.contains { self?.record($0)?.takesTheLine == true } ?? false }
        line.freed = { [weak self] in self?.ensureTicking() }
        pathMonitor.start(queue: DispatchQueue(label: "rivulet.downloads.path"))
    }

    private func loadManifest() {
        try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        DownloadTransfer.excludeFromBackup(Self.directory)
        let present = Set((try? FileManager.default.contentsOfDirectory(atPath: Self.directory.path)) ?? [])
        let launch = DownloadManifest.loadForLaunch(from: Self.manifestURL)
        manifestReadable = launch.canSave
        guard manifestReadable else { return }
        let loaded = launch.manifest
        let checked = loaded.reconciled(filesPresent: present)
        records = checked.records
        if checked != loaded || loaded.migratedFrom != nil { save() }
        pendingRemovals = DownloadsJSONFile.load([PendingRemoval].self, from: Self.removalsURL) ?? []
        musicPlaylists = DownloadsJSONFile.load([RememberedPlaylist].self, from: Self.playlistsURL) ?? []
        // A delete that raced a finishing transfer leaves a file named for no record. Never behind a
        // manifest that would not decode: those files are the only copy.
        if launch.safeToSweep {
            for name in DownloadRules.orphanedFiles(present, records: records) { removeFile(name) }
        }
    }

    /// Launch: re-attach live transfers, cancel orphans, then resume everything unfinished.
    func start() {
        guard manifestReadable else { return }
        Task {
            // Read on main after the await: a task whose completion already ran is no longer live.
            let tasks = await transfer.allTasks().filter { $0.state == .running || $0.state == .suspended }
            let plan = DownloadRules.reconcile(records, tasks: tasks.map { ($0.taskIdentifier, $0.taskDescription) })
            for task in tasks where plan.cancel.contains(task.taskIdentifier) { retire(task) }
            for (id, taskID) in plan.attach {
                activeTasks[id] = taskID
                update(id) { $0.state = .downloading }
            }
            reconciled = true
            await refreshServerID()
            ensureTicking()
            await networkChanged(away: NetworkPathMonitor.shared.isAwayPath)
            await drainRemovals()
        }
    }

    // MARK: - Queries

    /// The current Plex Home profile, or the last one when offline.
    var currentProfileID: String? {
        let id = PlexUserProfileManager.shared.selectedUser?.id
            ?? UserDefaults.standard.object(forKey: "selectedPlexUserId") as? Int
        return id.map(String.init)
    }

    /// The current profile's video downloads; all of them when there are no profiles. Music is
    /// `visibleMusicRecords`, so no video surface lists a song.
    var visibleRecords: [DownloadRecord] { allVisibleRecords.filter { $0.track == nil } }

    var visibleMusicRecords: [DownloadRecord] { allVisibleRecords.filter { $0.track != nil } }

    /// Video and music, for lookups by id.
    var allVisibleRecords: [DownloadRecord] {
        let shield = AdultLock.shared.shield
        let age = ViewerStore.shared.childAge
        return ownRecords.filter { record in
            guard !record.isHidden(by: shield), !LiveTVDataStore.shared.isWithheld(iptvProvider: record.providerID) else { return false }
            guard let age else { return true }
            return record.track == nil && !record.takesTheLine && AgeRating.suits(record.item.contentRating ?? record.metadata.contentRating, age: age)
        }
    }

    /// The visible ones and those behind the adult lock, which go on downloading.
    private var ownRecords: [DownloadRecord] {
        let accounts = Dictionary(uniqueKeysWithValues: registry.secondaryProviders.filter { $0.kind != .plex }
            .compactMap { provider in provider.serverUserID.map { (provider.id, $0) } })
        return DownloadRules.visible(records, profileID: currentProfileID,
                                     restricted: PlexUserProfileManager.shared.isRestrictedProfile, signedInAccounts: accounts)
    }

    /// The download of `ref`'s item, whichever server it is on.
    func record(for ref: MediaItemRef) -> DownloadRecord? {
        guard let key = DownloadIdentity.providerID(for: ref, selectedPlexMachineID: currentServerID) else { return nil }
        return record(providerID: key, itemID: ref.itemID)
    }

    /// The download of Plex `ratingKey` on `serverID`, or on the current server.
    func record(forRatingKey ratingKey: String, serverID: String?) -> DownloadRecord? {
        record(providerID: DownloadIdentity.plexProviderID(machineID: serverID ?? currentServerID), itemID: ratingKey)
    }

    private func record(providerID: String, itemID: String) -> DownloadRecord? {
        allVisibleRecords.first { $0.itemID == itemID && DownloadIdentity.matches($0.providerID, providerID) }
    }

    /// Bytes on disk for every download, posters and subtitles included.
    var storageUsed: Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: keys)) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: Set(keys)).totalFileAllocatedSize) ?? 0) }
    }

    /// A Plex `item`'s download on `serverID`, or on the current server, as a playback request.
    func localPlayback(for item: PlexMetadata, serverID: String? = nil) -> PlexPlaybackRequest? {
        guard let key = item.ratingKey, let record = record(forRatingKey: key, serverID: serverID) else { return nil }
        return localPlayback(record: record, server: (item.viewOffset, item.lastViewedAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }))
    }

    /// A Jellyfin or Emby `item`'s download, or a Plex item's, as a playback request.
    func localPlayback(for item: MediaItem) -> PlexPlaybackRequest? {
        guard let record = record(for: item.ref) else { return nil }
        let offset = item.userState.viewOffset > 0 ? Int(item.userState.viewOffset * 1000) : nil
        return localPlayback(record: record, server: (offset, item.userState.lastViewedAt))
    }

    /// A finished download as a playback request: local file, no headers, stored markers.
    /// The server's resume point wins unless an unsent offline one is newer.
    func localPlayback(record: DownloadRecord, server: (offsetMs: Int?, lastViewedAt: Date?)? = nil) -> PlexPlaybackRequest? {
        guard record.state == .completed, let name = record.fileName else { return nil }
        let url = Self.directory.appending(path: name)
        guard FileManager.default.fileExists(atPath: url.path) else {
            fail(record.id, String(localized: "File missing"))
            return nil
        }

        var meta = record.metadata
        if var media = meta.Media, let index = media.firstIndex(where: { String($0.id) == record.sourceID }) {
            media.insert(media.remove(at: index), at: 0)
            meta.Media = media
        }
        if let server {
            let pending = OfflineProgress.log.entries.first {
                DownloadIdentity.matches($0.providerID, record.providerID) && $0.profileID == currentProfileID
                    && $0.itemID == record.itemID
            }
            meta.viewOffset = OfflineProgressLog.resumeOffsetMs(
                serverOffsetMs: server.offsetMs, serverLastViewedAt: server.lastViewedAt, pending: pending)
        }
        let resume = meta.resumeSeconds
        let resumes = meta.durationSeconds > 0
            ? WatchProgressPolicy.hasResumePoint(offsetSeconds: resume, runtimeSeconds: meta.durationSeconds)
            : WatchProgressPolicy.hasResumePoint(offsetSeconds: resume)
        // Progress reports go to a Plex server only when it is the one that made the download.
        let machineID = DownloadIdentity.plexMachineID(of: record.providerID)
        let session = !record.isPlex ? nil : (machineID == nil || machineID == currentServerID ? config() : otherServerConfig(machineID))

        var request = PlexPlaybackRequest(
            item: meta,
            url: url,
            headers: [:],
            markers: (meta.Marker ?? []).sorted { ($0.startTimeOffset ?? 0) < ($1.startTimeOffset ?? 0) },
            serverURL: session?.serverURL ?? "",
            token: session?.token ?? "",
            quality: .original,
            plan: .original,
            sourceKbps: nil,
            mediaIndex: 0,
            transcodeSessionID: nil,
            measuredKbps: nil,
            measuredAt: nil,
            startTime: resumes ? resume : nil
        )
        request.localSidecars = record.subtitleFiles.map {
            SubtitleSidecar(
                url: Self.directory.appending(path: $0.fileName), name: $0.title, language: $0.language,
                isForced: $0.isForced, isHearingImpaired: false, isDefault: false, formatHint: $0.codec)
        }
        request.localArtworkURL = record.posterFileName.map { Self.directory.appending(path: $0) }
        request.downloadProviderID = record.providerID
        return request
    }

    /// Keeps a download's resume point current so an offline play resumes where the last one stopped.
    func noteProgress(for request: PlexPlaybackRequest, offsetMs: Int, watched: Bool, persist: Bool) {
        guard let key = request.item.ratingKey, let providerID = request.downloadProviderID,
              let id = ownRecords.first(where: { $0.itemID == key && DownloadIdentity.matches($0.providerID, providerID) })?.id,
              let index = records.firstIndex(where: { $0.id == id }) else { return }
        // Written directly: PlexMetadata's == sees only ratingKey, so `update` would skip it.
        if watched {
            records[index].metadata.viewOffset = nil
            records[index].metadata.viewCount = max(1, records[index].metadata.viewCount ?? 0)
        } else {
            records[index].metadata.viewOffset = offsetMs
        }
        if persist { save() }
        // Reported at the end or on leaving. A player still on the last frame keeps the file it has open.
        if watched, DownloadRules.deletesAfterWatching(records[index], enabled: UserDefaults.standard.bool(forKey: Self.deleteWatchedKey)) {
            delete(recordID: id)
        }
    }

    // MARK: - Actions

    /// The Download Quality setting.
    private static var chosenQuality: StreamingQuality {
        UserDefaults.standard.string(forKey: qualityKey).flatMap(StreamingQuality.init(rawValue:)) ?? .original
    }

    /// Starts a download, or retries a failed one. `quality` (else the Download Quality setting) applies
    /// where the server converts: Plex, and Emby with Emby Premiere. Jellyfin always sends the original file.
    func download(_ item: MediaItem, quality: StreamingQuality? = nil) {
        guard manifestReadable, IOSDownloadGate.canDownload(item.ref),
              let key = DownloadIdentity.providerID(for: item.ref, selectedPlexMachineID: currentServerID) else { return }
        let plexMachineID = DownloadIdentity.plexMachineID(of: key)
        let provider = registry.provider(for: item.ref.providerID)
        if key.hasPrefix("plex:") {
            guard (plexMachineID.flatMap { $0 == currentServerID ? nil : otherServerConfig($0) } ?? config()) != nil else { return }
        } else if provider == nil {
            return
        }
        if let existing = record(for: item.ref) {
            if case .failed = existing.state { retry(recordID: existing.id) }
            return
        }
        // Auto has no meaning offline, so anything but a step is Original.
        var chosen = StreamingQuality.original
        if key.hasPrefix("plex:") || provider is any DownloadConverting, case .step(let step) = quality ?? Self.chosenQuality {
            chosen = .step(step)
        }
        records.append(DownloadRecord(
            providerID: key, profileID: currentProfileID, accountID: key.hasPrefix("plex:") ? nil : provider?.serverUserID,
            itemID: item.ref.itemID, quality: chosen.rawValue, state: .waitingForServer,
            item: item.storedForDownload(providerID: key),
            metadata: key.hasPrefix("plex:") ? item.plexStub : ProviderPlaybackMetadata.listing(item: item)))
        save()
        markAdults()
        ensureTicking()
    }

    /// Notes where each new IPTV title sits, at once: with the lock closed it is hidden until then.
    private func markAdults() {
        for record in records where record.takesTheLine && record.adultMark == nil {
            guard let provider = registry.provider(for: record.providerID) as? any AdultMarking else { continue }
            let ref = MediaItemRef(providerID: record.providerID, itemID: record.itemID)
            Task {
                guard let mark = await provider.adultMark(of: ref) else { return }
                update(record.id) { $0.adultMark = mark }
            }
        }
    }

    /// Every episode of a season, started together so the session queues them at once.
    func downloadSeason(_ season: MediaItem, quality: StreamingQuality? = nil) async throws {
        guard let provider = registry.provider(for: season.ref.providerID) else { throw MediaProviderError.unreachable }
        let episodes = try await provider.children(of: season.ref).filter { $0.kind == .episode }
        for episode in episodes.sorted(by: { ($0.episodeNumber ?? 0) < ($1.episodeNumber ?? 0) }) {
            download(episode, quality: quality)
        }
    }

    /// Every episode of a show, or only the next `count` to watch. Ones already downloaded are left as they are.
    func downloadShow(_ show: MediaItem, next count: Int? = nil) async throws {
        guard let provider = registry.provider(for: show.ref.providerID) else { throw MediaProviderError.unreachable }
        let episodes = try await provider.allEpisodes(of: show.ref)
        for episode in count.map({ DownloadRules.nextToWatch(episodes, count: $0) }) ?? episodes {
            download(episode)
        }
    }

    func retry(recordID id: String) {
        guard let record = record(id), case .failed = record.state else { return }
        authRetried.remove(id)
        refusals[id] = nil
        update(id) {
            $0.state = .waitingForServer
            $0.fileName = nil
            $0.completedAt = nil
            // A server that would not convert is asked again with the size chosen now.
            if $0.wantsConversion, !$0.isPlex, $0.conversion == nil {
                $0.quality = Self.chosenQuality.rawValue
                $0.sourceID = nil
            }
        }
        ensureTicking()
    }

    /// Stops a download, keeping resume data, until `resume`.
    func pause(recordID id: String) {
        guard let record = record(id), !record.state.isSettled else { return }
        activeTasks[id] = nil
        set(id, .pausedByUser)
        Task {
            for task in await transfer.allTasks() where task.taskDescription == id {
                retiredTasks.insert(task.taskIdentifier)
                transfer.pause(task)
            }
        }
    }

    func resume(recordID id: String) {
        guard let index = records.firstIndex(where: { $0.id == id }), records[index].state == .pausedByUser else { return }
        // Written directly: `update` keeps a user pause against every other writer.
        records[index].state = .waitingForServer
        save()
        ensureTicking()
    }

    /// Cancels or removes a download: its task, files, resume data, record and server queue item.
    func delete(recordID id: String) {
        guard let record = record(id) else { return }
        records.removeAll { $0.id == id }
        activeTasks[id] = nil
        save()
        removeFiles(id)
        Task {
            await transfer.cancel(recordID: id)
            removeFiles(id)
            await removeServerCopy(of: record)
        }
    }

    /// Delete All reaches every profile's downloads only for the Plex Home administrator, or with no profiles.
    var deleteAllRemovesEverything: Bool {
        let profiles = PlexUserProfileManager.shared
        return !profiles.isRestrictedProfile && (profiles.selectedUser.map(\.admin) ?? (currentProfileID == nil))
    }

    func deleteAll() {
        for record in deleteAllRemovesEverything ? records : allVisibleRecords { delete(recordID: record.id) }
    }

    // MARK: - Transfer events

    func handle(_ event: DownloadTransfer.Event) {
        switch event {
        case let .progress(id, taskID, received, expected):
            guard accepts(id, taskID, progress: true) else { return }
            activeTasks[id] = taskID
            // An IPTV file was not asked for its size beforehand.
            if let expected, let record = record(id), record.takesTheLine, record.expectedBytes == nil, !hasRoom(for: expected - received) {
                retiredTasks.insert(taskID)
                activeTasks[id] = nil
                Task { await transfer.cancel(recordID: id) }
                return fail(id, DownloadRules.noSpaceReason)
            }
            // More than an error page.
            if received > 1_000_000 { refusals[id] = nil }
            update(id, save: false) {
                guard !$0.state.isSettled else { return }
                $0.receivedBytes = received
                if $0.takesTheLine { $0.expectedBytes = $0.expectedBytes ?? expected }
                $0.state = .downloading
            }

        case let .finished(id, taskID, fileName, bytes, etag):
            guard accepts(id, taskID), let record = record(id) else {
                // A deleted or superseded download's file has no owner.
                if manifestReadable, record(id)?.fileName != fileName { removeFile(fileName) }
                return
            }
            activeTasks[id] = nil
            authRetried.remove(id)
            refusals[id] = nil
            // PMS ignores If-Range, so a resume onto a changed file only shows here.
            if (record.expectedBytes.map { $0 != bytes } ?? false) || (record.etag != nil && etag != nil && record.etag != etag) {
                removeFile(fileName)
                return fail(id, DownloadRules.mismatchReason)
            }
            update(id) {
                $0.fileName = fileName
                $0.receivedBytes = bytes
                $0.expectedBytes = bytes
                $0.state = .completed
                $0.completedAt = Date()
                $0.queueItemID = nil
                $0.conversion = nil
            }
            Task { await removeServerCopy(of: record) }

        case let .rejected(id, taskID, status):
            guard accepts(id, taskID) else { return }
            activeTasks[id] = nil
            try? FileManager.default.removeItem(at: DownloadTransfer.resumeDataURL(id))
            if status == 404 { forgetConversion(id) }
            if record(id)?.takesTheLine == true, ![0, 404, 410].contains(status) {
                refusedLine(id, status: status)
            } else if status == 401, authRetried.insert(id).inserted {
                // Resume data replays the old token; start over with the current one.
                set(id, .waitingForServer)
            } else {
                set(id, DownloadRules.state(afterRejectedStatus: status, converted: record(id)?.isOnServerQueue == true, kind: record(id)?.kind ?? .plex))
            }
            ensureTicking()

        case let .interrupted(id, taskID, state):
            guard accepts(id, taskID) else { return }
            activeTasks[id] = nil
            // Cut in the middle: what came is kept, and the panel is left alone for a while.
            if record(id)?.takesTheLine == true, state == .waitingForServer { _ = refusals[id, default: .init()].refused(at: Date()) }
            set(id, state)
            ensureTicking()
        }
    }

    /// Mostly a panel that still counts another stream, whatever status it says it with.
    private func refusedLine(_ id: String, status: Int) {
        if refusals[id, default: .init()].refused(at: Date()) {
            set(id, .waitingForServer)
        } else {
            refusals[id] = nil
            fail(id, String(localized: "The server refused the download (HTTP \(status))"))
        }
    }

    /// Stops the IPTV transfers, keeping what came. Returns once their connections are closed.
    private func giveUpTheLine() async -> Bool {
        let given = activeTasks.filter { record($0.key)?.takesTheLine == true }
        guard !given.isEmpty else { return false }
        for (id, taskID) in given {
            activeTasks[id] = nil
            retiredTasks.insert(taskID)
            set(id, .waitingForPlayback)
        }
        for task in await transfer.allTasks() where given.values.contains(task.taskIdentifier) {
            await withCheckedContinuation { done in transfer.pause(task) { done.resume() } }
        }
        ensureTicking()
        return true
    }

    /// Events from a retired task are stale, and so is progress from an unbound one once launch reconciled.
    private func accepts(_ id: String, _ taskID: Int, progress: Bool = false) -> Bool {
        guard record(id) != nil, !retiredTasks.contains(taskID) else { return false }
        if let bound = activeTasks[id] { return bound == taskID }
        return !(progress && reconciled)
    }

    // MARK: - Work loop

    /// Every 3 s while anything waits: conversions poll, waiting items retry, paused ones resume.
    func ensureTicking() {
        guard reconciled, ticker == nil else { return }
        ticker = Task {
            while advanceWaiting() {
                try? await Task.sleep(for: .seconds(3))
            }
            ticker = nil
        }
    }

    /// Starts work on each record that has no transfer. False when none needs any.
    private func advanceWaiting() -> Bool {
        // A record hidden from this profile or account waits for its owner and keeps nothing running.
        let pending = DownloadRules.pending(records, visibleIDs: Set(ownRecords.map(\.id)), activeIDs: Set(activeTasks.keys))
        let waiting = DownloadRules.waitingForTheLine(
            pending, carrying: Set(activeTasks.keys.compactMap { record($0)?.providerID }), isTaken: line.isTaken)
        for record in pending where !busy.contains(record.id) {
            if let state = waiting[record.id] {
                set(record.id, state)
            } else if refusals[record.id].map({ $0.waitsUntil > Date() }) ?? false {
                set(record.id, .waitingForServer)
            } else {
                Task { await advance(record.id) }
            }
        }
        return !pending.isEmpty
    }

    /// One step for one record: plan it, poll its conversion, or start its transfer.
    private func advance(_ id: String) async {
        guard busy.insert(id).inserted else { return }
        defer { busy.remove(id) }
        guard let record = record(id), !record.state.isSettled, activeTasks[id] == nil else { return }
        guard record.isPlex else { return await advanceProvider(id) }
        if currentServerID == nil { await refreshServerID() }
        // Another of the account's servers downloads from that server directly.
        let other = otherServerConfig(DownloadIdentity.plexMachineID(of: record.providerID))
        guard let (serverURL, token) = other ?? config() else { return set(id, .waitingForServer) }
        if ServerLocation.classify(serverURL) == .relay {
            return record.sourceID == nil ? fail(id, DownloadRules.relayReason) : set(id, .waitingForServer)
        }
        if other == nil {
            guard let serverID = currentServerID else { return set(id, .waitingForServer) }
            let key = DownloadIdentity.plexProviderID(machineID: serverID)
            if record.providerID == "plex:" { update(id) { $0.providerID = key } }
            // A server this profile no longer sees waits until it is back.
            guard self.record(id)?.providerID == key else { return set(id, .waitingForServer) }
        }

        do {
            if record.track != nil { return try await advancePlexMusic(id, serverURL: serverURL, token: token) }
            if record.sourceID == nil {
                try await plan(id, serverURL: serverURL, token: token)
            }
            guard let planned = self.record(id), !planned.state.isSettled else { return }
            if planned.quality == StreamingQuality.original.rawValue {
                try await startOriginal(id, serverURL: serverURL, token: token)
            } else {
                try await advanceConversion(id, serverURL: serverURL, token: token)
            }
        } catch PlexAPIError.httpError(let status, _) {
            if status == 404 { forgetConversion(id) }
            if let reason = DownloadRules.failureReason(httpStatus: status, kind: .plex) { fail(id, reason) } else { set(id, .waitingForServer) }
        } catch PlexAPIError.parsingError {
            fail(id, String(localized: "The server sent a response Rivulet couldn't read"))
        } catch {
            set(id, .waitingForServer)
        }
    }

    /// Full metadata, the version, and Original vs a conversion. Saves the poster and subtitles.
    private func plan(_ id: String, serverURL: String, token: String) async throws {
        guard let key = record(id)?.itemID else { return }
        let full = try await network.getFullMetadata(serverURL: serverURL, authToken: token, ratingKey: key)
        guard let record = record(id) else { return }
        // The browse-time item lacks the hierarchy; the full metadata has it.
        let listItem = MediaItem.plexDownloadCopy(full, providerID: record.providerID)
        let step: QualityStep? = if case .step(let step) = StreamingQuality(rawValue: record.quality) { step } else { nil }
        let chosen = VersionRanking.select(.best, in: full.Media ?? [], capKbps: step?.kbps).media.first

        switch DownloadRules.plan(step: step, media: chosen) {
        case .refused(let reason):
            update(id) {
                $0.metadata = full
                $0.item = listItem
            }
            return fail(id, reason)
        case .original(let partID):
            update(id) {
                $0.metadata = full
                $0.item = listItem
                $0.sourceID = chosen.map { String($0.id) }
                $0.partID = partID
                $0.quality = StreamingQuality.original.rawValue
            }
        case .converted(let step):
            update(id) {
                $0.metadata = full
                $0.item = listItem
                $0.sourceID = chosen.map { String($0.id) }
                $0.partID = chosen?.Part?.first?.id
                $0.quality = StreamingQuality.step(step).rawValue
            }
        }
        await saveExtras(id, serverURL: serverURL, token: token)
    }

    private func startOriginal(_ id: String, serverURL: String, token: String) async throws {
        guard let record = record(id),
              let part = record.metadata.Media?.first(where: { String($0.id) == record.sourceID })?
                .Part?.first(where: { $0.id == record.partID }),
              let key = part.key,
              let request = network.partDownloadRequest(serverURL: serverURL, authToken: token, partKey: key)
        else { return fail(id, DownloadRules.noFileReason) }
        try await startTransfer(id, request: request, fallbackSize: part.size.map(Int64.init))
    }

    /// Queues the conversion, polls it, and fetches the file once the server has it.
    private func advanceConversion(_ id: String, serverURL: String, token: String) async throws {
        guard let record = record(id), let step = QualityStep.step(kbps: Int(record.quality) ?? 0) else {
            return fail(id, DownloadRules.noFileReason)
        }
        let queueID = try await queueID(serverURL: serverURL, token: token)
        guard let itemID = record.queueItemID else {
            // An add that timed out may have queued it anyway; take that one over a second conversion.
            let queued = try await network.liveDownloadQueueItemIDs(
                serverURL: serverURL, authToken: token, queueID: queueID, ratingKey: record.itemID)
            let claimed = Set(records.compactMap(\.queueItemID) + pendingRemovals.map(\.itemID))
            let itemID: Int
            if let free = queued.first(where: { !claimed.contains($0) }) {
                itemID = free
            } else {
                let media = record.metadata.Media ?? []
                let index = media.count > 1 ? media.firstIndex { String($0.id) == record.sourceID } : nil
                itemID = try await network.addToDownloadQueue(
                    serverURL: serverURL, authToken: token, queueID: queueID,
                    ratingKey: record.itemID, mediaIndex: index, maxVideoBitrateKbps: step.kbps)
            }
            guard self.record(id) != nil else {
                // Deleted while the request was out.
                return await removeServerItem(itemID, serverID: DownloadIdentity.plexMachineID(of: record.providerID) ?? "")
            }
            return update(id) {
                $0.queueItemID = itemID
                $0.state = .preparing(progress: 0)
            }
        }

        let item: PlexDownloadQueueItem
        do {
            item = try await network.downloadQueueItem(serverURL: serverURL, authToken: token, queueID: queueID, itemID: itemID)
        } catch PlexAPIError.notFound {
            forgetConversion(id)
            return fail(id, DownloadRules.conversionGoneReason)
        }
        switch DownloadRules.state(for: item) {
        case .downloading:
            if record.outputLabel == nil,
               let decision = try? await network.downloadQueueDecision(
                serverURL: serverURL, authToken: token, queueID: queueID, itemID: itemID),
               let height = decision.height {
                update(id) { $0.outputLabel = "\(height)p" }
            }
            guard let request = network.downloadQueueMediaRequest(
                serverURL: serverURL, authToken: token, queueID: queueID, itemID: itemID) else { return }
            try await startTransfer(id, request: request, fallbackSize: nil)
        case .failed(let reason):
            forgetConversion(id)
            fail(id, reason)
            await removeServerItem(itemID, serverID: DownloadIdentity.plexMachineID(of: record.providerID) ?? "")
        case let state:
            set(id, state)
        }
    }

    /// The status, size and ETag the file would come with. Plex answers HEAD; Jellyfin and Emby do not,
    /// so they get a one-byte range and the body is dropped as soon as the headers are in.
    private func probeFile(_ request: URLRequest, ranged: Bool) async throws -> (status: Int, length: Int64?, etag: String?) {
        var head = request
        head.timeoutInterval = 20
        let response: URLResponse
        if ranged {
            head.setValue("bytes=0-0", forHTTPHeaderField: "Range")
            let (bytes, answer) = try await probe.bytes(for: head)
            bytes.task.cancel()
            response = answer
        } else {
            head.httpMethod = "HEAD"
            response = try await probe.data(for: head).1
        }
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (http.statusCode,
                DownloadRules.totalLength(status: http.statusCode, contentRange: http.value(forHTTPHeaderField: "Content-Range"),
                                          contentLength: http.expectedContentLength),
                http.value(forHTTPHeaderField: "ETag"))
    }

    /// Checks the file, space and network, then starts or resumes the background transfer.
    func startTransfer(_ id: String, request: URLRequest, fallbackSize: Int64?, ranged: Bool = false) async throws {
        let cellular = UserDefaults.standard.bool(forKey: DownloadTransfer.cellularKey)
        let away = NetworkPathMonitor.shared.isAwayPath
        if !cellular, away { return set(id, .waitingForNetwork) }
        let found = try await probeFile(request, ranged: ranged)
        if found.status == 503, record(id)?.queueItemID != nil { return set(id, .preparing(progress: 100)) }
        guard (200...299).contains(found.status) else {
            throw PlexAPIError.httpError(statusCode: found.status, data: nil)
        }
        let length = found.length ?? fallbackSize
        let etag = found.etag
        if let length, !hasRoom(for: length) { return fail(id, DownloadRules.noSpaceReason) }
        guard let record = record(id), !record.state.isSettled, activeTasks[id] == nil else { return }

        // PMS ignores If-Range, so resume only onto the same file: same size and ETag.
        // Resume data also keeps its request's cellular flag, which must still work on this path.
        let resumeURL = DownloadTransfer.resumeDataURL(id)
        let flagFits = DownloadRules.pathAction(
            away: away, cellularAllowed: cellular, taskAllowsCellular: record.cellularAllowed ?? false) == .run
        let resumeData = flagFits && record.expectedBytes == length && record.etag == etag
            ? try? Data(contentsOf: resumeURL) : nil
        try? FileManager.default.removeItem(at: resumeURL)
        activeTasks[id] = if let resumeData {
            transfer.resume(data: resumeData, recordID: id, expectedBytes: length)
        } else {
            transfer.start(request: request, recordID: id, expectedBytes: length, cellular: cellular)
        }
        update(id) {
            $0.etag = etag
            $0.expectedBytes = length
            if resumeData == nil {
                $0.receivedBytes = 0
                $0.cellularAllowed = cellular
            }
            $0.state = .downloading
        }
    }

    /// Starts or resumes an IPTV transfer. The file is not probed first: that is a stream too, and the panel would
    /// refuse the next. The size comes with the first bytes, and the session itself checks a resumed file is the same.
    private func startOnTheLine(_ id: String, request: URLRequest) {
        let cellular = UserDefaults.standard.bool(forKey: DownloadTransfer.cellularKey)
        let away = NetworkPathMonitor.shared.isAwayPath
        if !cellular, away { return set(id, .waitingForNetwork) }
        // Playback may have begun while this was prepared.
        guard !line.isTaken else { return set(id, .waitingForPlayback) }
        guard let record = record(id), !record.state.isSettled, activeTasks[id] == nil else { return }
        let resumeURL = DownloadTransfer.resumeDataURL(id)
        let flagFits = DownloadRules.pathAction(
            away: away, cellularAllowed: cellular, taskAllowsCellular: record.cellularAllowed ?? false) == .run
        let resumeData = flagFits ? try? Data(contentsOf: resumeURL) : nil
        try? FileManager.default.removeItem(at: resumeURL)
        activeTasks[id] = if let resumeData {
            transfer.resume(data: resumeData, recordID: id, expectedBytes: record.expectedBytes)
        } else {
            transfer.start(request: request, recordID: id, expectedBytes: nil, cellular: cellular)
        }
        update(id) {
            if resumeData == nil {
                $0.receivedBytes = 0
                $0.expectedBytes = nil
                $0.cellularAllowed = cellular
            }
            $0.state = .downloading
        }
    }

    // MARK: - Jellyfin, Emby and IPTV

    /// One step for a record on a server beside Plex: plan it, then fetch its original file or a converted one.
    private func advanceProvider(_ id: String) async {
        guard let record = record(id), let provider = registry.provider(for: record.providerID) else {
            return set(id, .waitingForServer)
        }
        // Another account on the same server is not the one that started this.
        if let owner = record.accountID, let current = provider.serverUserID, owner != current {
            return set(id, .waitingForServer)
        }
        do {
            if record.sourceID == nil {
                if record.track != nil { try await planProviderMusic(id, provider: provider) } else { try await planProvider(id, provider: provider) }
            }
            guard let planned = self.record(id), !planned.state.isSettled else { return }
            if planned.wantsConversion {
                guard let converter = provider as? any DownloadConverting else { return fail(id, DownloadRules.noFileReason) }
                return try await advanceProviderConversion(id, converter: converter)
            }
            let source = try await provider.downloadSource(
                for: MediaItemRef(providerID: provider.id, itemID: planned.itemID), sourceID: planned.sourceID)
            if planned.takesTheLine {
                startOnTheLine(id, request: source.request)
            } else {
                try await startTransfer(id, request: source.request, fallbackSize: planned.expectedBytes, ranged: true)
            }
        } catch PlexAPIError.httpError(let status, _) {
            if let reason = DownloadRules.failureReason(httpStatus: status, kind: record.kind ?? .jellyfin) {
                fail(id, reason)
            } else {
                set(id, .waitingForServer)
            }
        } catch MediaProviderError.unauthorized {
            fail(id, DownloadRules.failureReason(httpStatus: 401, kind: record.kind ?? .jellyfin) ?? "")
        } catch MediaProviderError.notFound {
            fail(id, DownloadRules.failureReason(httpStatus: 404, kind: record.kind ?? .jellyfin) ?? "")
        } catch MediaProviderError.notPlayable {
            fail(id, DownloadRules.noFileReason)
        } catch {
            set(id, .waitingForServer)
        }
    }

    /// The version, the player's metadata, the poster and the external subtitles.
    private func planProvider(_ id: String, provider: any MediaProvider) async throws {
        guard let record = record(id) else { return }
        // An unread policy throws, and the record waits for the server; only an explicit no fails it.
        guard try await provider.canDownloadMedia() else { return fail(id, DownloadRules.notAllowedReason) }
        let ref = MediaItemRef(providerID: provider.id, itemID: record.itemID)
        let detail = try await provider.fullDetail(for: ref)
        // Skip markers are per version on some servers, so ask for the one that will be downloaded.
        let picked = VersionRanking.choose(.best, from: detail.mediaSources)?.id
        let extras = await provider.playbackExtras(for: ref, sourceID: picked)
        let plan = try ProviderDownloadPlanner.plan(detail: detail, extras: extras, choice: picked.map(VersionChoice.source) ?? .best)
        let quality = DownloadRules.quality(asked: record.quality, sourceKbps: detail.mediaSources.first { $0.id == plan.sourceID }?.sourceKbps)
        guard self.record(id) != nil else { return }
        update(id) {
            $0.quality = quality.rawValue
            $0.sourceID = plan.sourceID
            $0.item = plan.item.storedForDownload(providerID: record.providerID)
            $0.metadata = plan.metadata
        }
        await saveProviderExtras(id, plan: plan, provider: provider)
    }

    /// Asks the server for the smaller copy, follows it, and fetches the file once it is ready.
    private func advanceProviderConversion(_ id: String, converter: any DownloadConverting) async throws {
        guard let record = record(id), let step = QualityStep.step(kbps: Int(record.quality) ?? 0) else {
            return fail(id, DownloadRules.noFileReason)
        }
        let ref = MediaItemRef(providerID: converter.id, itemID: record.itemID)
        guard let conversion = record.conversion else {
            let started: ServerConversion
            do {
                started = try await converter.startConversion(of: ref, kbps: step.kbps)
            } catch MediaProviderError.unreachable {
                throw MediaProviderError.unreachable
            } catch is MediaProviderError {
                return fail(id, DownloadRules.conversionRefusedReason)
            }
            // Deleted while the request was out.
            guard self.record(id) != nil else { return await removeConversion(jobID: started.jobID, providerID: record.providerID) }
            return update(id) {
                $0.conversion = started
                $0.state = .preparing(progress: 0)
            }
        }
        if !conversion.isPrepared {
            if let last = conversionPolls[id], Date().timeIntervalSince(last) < Self.conversionPollInterval { return }
            conversionPolls[id] = Date()
            let status: ConversionStatus
            do {
                status = try await converter.conversionStatus(conversion, of: ref)
            } catch MediaProviderError.notFound {
                forgetConversion(id)
                return fail(id, DownloadRules.conversionGoneReason)
            }
            switch status {
            case .converting(let progress):
                return set(id, .preparing(progress: progress ?? 0))
            case .failed:
                forgetConversion(id)
                fail(id, DownloadRules.conversionFailedReason)
                return await removeConversion(jobID: conversion.jobID, providerID: record.providerID)
            case .ready(let source):
                conversionPolls[id] = nil
                if let source { try await adopt(source, for: id, ref: ref, provider: converter) }
                update(id) { $0.conversion?.isPrepared = true }
            }
        }
        guard let ready = self.record(id), !ready.state.isSettled else { return }
        try await startTransfer(id, request: converter.conversionSource(conversion).request, fallbackSize: nil, ranged: true)
    }

    /// The converted file has its own tracks and subtitles, so the player must not be told the original's.
    private func adopt(_ source: MediaSource, for id: String, ref: MediaItemRef, provider: any MediaProvider) async throws {
        var detail = try await provider.fullDetail(for: ref)
        let extras = await provider.playbackExtras(for: ref, sourceID: record(id)?.sourceID)
        detail.mediaSources = [source]
        let plan = try ProviderDownloadPlanner.plan(detail: detail, extras: extras, choice: .best)
        update(id) {
            $0.sourceID = plan.sourceID
            $0.metadata = plan.metadata
            $0.outputLabel = source.videoTracks.first?.height.map { "\($0)p" }
        }
        await saveProviderExtras(id, plan: plan, provider: provider)
    }

    /// The poster and the external subtitles as files. Failures are skipped.
    private func saveProviderExtras(_ id: String, plan: ProviderDownloadPlan, provider: any MediaProvider) async {
        guard let record = record(id) else { return }
        var poster: String?
        let art = record.item.kind == .episode
            ? record.item.grandparentArtwork?.poster ?? record.item.artwork.poster : record.item.artwork.poster
        if let art, let data = await fetchPlain(provider.imageURL(art, width: 600, height: 900)) {
            poster = "\(id).poster.jpg"
            try? data.write(to: Self.directory.appending(path: "\(id).poster.jpg"), options: .atomic)
        }
        var subtitles: [DownloadRecord.SubtitleFile] = []
        for (n, sidecar) in plan.sidecars.enumerated() {
            guard let data = await fetchPlain(sidecar.url) else { continue }
            let name = "\(id).sub\(n).\(sidecar.ext)"
            guard (try? data.write(to: Self.directory.appending(path: name), options: .atomic)) != nil else { continue }
            subtitles.append(.init(fileName: name, language: sidecar.language, title: sidecar.title,
                                   codec: sidecar.ext, isForced: sidecar.isForced))
        }
        // Deleted while these were fetched.
        guard self.record(id) != nil else { return removeFiles(id) }
        update(id) {
            $0.posterFileName = poster
            $0.subtitleFiles = subtitles
        }
    }

    /// A small GET; the URL carries any key it needs.
    func fetchPlain(_ url: URL) async -> Data? {
        guard let (data, response) = try? await probe.data(for: URLRequest(url: url, timeoutInterval: 30)),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// Foreground or a server switch: learn the server's id, and move transfers whose host is gone.
    private func serverChanged() async {
        await refreshServerID()
        if let (serverURL, _) = config(), let serverID = currentServerID {
            for task in await transfer.allTasks() {
                guard let id = task.taskDescription, let owner = record(id), owner.isPlex,
                      DownloadIdentity.matches(owner.providerID, DownloadIdentity.plexProviderID(machineID: serverID)),
                      DownloadRules.hostChanged(taskURL: task.originalRequest?.url, serverURL: serverURL) else { continue }
                // Resume data is bound to the old host, so this one starts over.
                retire(task)
                activeTasks[id] = nil
                try? FileManager.default.removeItem(at: DownloadTransfer.resumeDataURL(id))
                set(id, .waitingForServer)
            }
        }
        ensureTicking()
        await drainRemovals()
    }

    /// The path or the cellular setting changed: show or lift Waiting for Wi-Fi, and move
    /// transfers whose request can't use this path.
    private func networkChanged(away: Bool) async {
        guard reconciled, !activeTasks.isEmpty else { return }
        let cellular = UserDefaults.standard.bool(forKey: DownloadTransfer.cellularKey)
        let tasks = await transfer.allTasks()
        for (id, taskID) in activeTasks {
            guard let record = record(id), let task = tasks.first(where: { $0.taskIdentifier == taskID }) else { continue }
            switch DownloadRules.pathAction(away: away, cellularAllowed: cellular, taskAllowsCellular: record.cellularAllowed ?? false) {
            case .run:
                if record.state == .waitingForNetwork { set(id, .downloading) }
            case .wait:
                set(id, .waitingForNetwork)
            case .stop:
                retiredTasks.insert(taskID)
                transfer.pause(task)
                activeTasks[id] = nil
                set(id, .waitingForNetwork)
            case .restart:
                retire(task)
                activeTasks[id] = nil
                try? FileManager.default.removeItem(at: DownloadTransfer.resumeDataURL(id))
            }
        }
        ensureTicking()
    }

    // MARK: - Helpers

    func config() -> (serverURL: String, token: String)? {
        guard let url = auth.selectedServerURL, let token = auth.selectedServerToken else { return nil }
        return (url, token)
    }

    /// One of the account's other Plex servers (#87), by machineIdentifier; nil for
    /// the selected server or one this profile no longer sees.
    func otherServerConfig(_ serverID: String?) -> (serverURL: String, token: String)? {
        guard let serverID, !serverID.isEmpty, serverID != currentServerID,
              let server = PlexExtraServers.shared.current.first(where: { $0.machineID == serverID }),
              let token = PlexExtraServers.shared.token(for: server) else { return nil }
        return (server.url, token)
    }

    private func refreshServerID() async {
        if let id = auth.selectedServer?.clientIdentifier {
            currentServerID = id
        } else if let (url, token) = config(), let id = try? await network.serverIdentity(serverURL: url, authToken: token) {
            currentServerID = id
        }
    }

    private func queueID(serverURL: String, token: String) async throws -> Int {
        if let cached = queueIDs[serverURL] { return cached }
        let id = try await network.downloadQueueID(serverURL: serverURL, authToken: token)
        queueIDs[serverURL] = id
        return id
    }

    /// Deletes what a server made for this download: a Plex queue item, or another server's conversion.
    private func removeServerCopy(of record: DownloadRecord) async {
        if let conversion = record.conversion {
            await removeConversion(jobID: conversion.jobID, providerID: record.providerID)
        }
        await removeServerItem(record.queueItemID, serverID: DownloadIdentity.plexMachineID(of: record.providerID) ?? "")
    }

    /// Remembers the job so a delete made offline still reaches its server.
    private func removeConversion(jobID: String, providerID: String) async {
        pendingRemovals.append(PendingRemoval(serverID: providerID, itemID: 0, jobID: jobID))
        saveRemovals()
        await drainConversions()
    }

    /// Deletes the pending conversion jobs of every signed-in server; ones that fail wait for the next try.
    private func drainConversions() async {
        for removal in pendingRemovals {
            guard let jobID = removal.jobID,
                  let converter = registry.provider(for: removal.serverID) as? any DownloadConverting else { continue }
            do {
                try await converter.removeConversion(jobID: jobID)
            } catch MediaProviderError.notFound {
            } catch {
                continue
            }
            pendingRemovals.removeAll { $0 == removal }
        }
        saveRemovals()
    }

    /// Remembers the queue item so a delete made offline or on another server still reaches it.
    private func removeServerItem(_ itemID: Int?, serverID: String) async {
        guard let itemID, !serverID.isEmpty else { return }
        pendingRemovals.append(PendingRemoval(serverID: serverID, itemID: itemID))
        saveRemovals()
        await drainRemovals()
    }

    /// Deletes the current server's pending queue items; ones that fail wait for the next try.
    private func drainRemovals() async {
        await drainConversions()
        guard let serverID = currentServerID, pendingRemovals.contains(where: { $0.serverID == serverID }),
              let (url, token) = config(), let queueID = try? await queueID(serverURL: url, token: token) else { return }
        for removal in pendingRemovals where removal.serverID == serverID {
            do {
                try await network.removeDownloadQueueItem(serverURL: url, authToken: token, queueID: queueID, itemID: removal.itemID)
            } catch PlexAPIError.notFound, PlexAPIError.httpError(statusCode: 404, _) {
            } catch {
                continue
            }
            pendingRemovals.removeAll { $0 == removal }
        }
        saveRemovals()
    }

    private func saveRemovals() {
        try? DownloadsJSONFile.save(pendingRemovals, to: Self.removalsURL)
    }

    /// Cancels a task the app no longer wants; anything it already posted is ignored.
    private func retire(_ task: URLSessionTask) {
        retiredTasks.insert(task.taskIdentifier)
        transfer.cancel(task)
    }

    private func removeFile(_ name: String) {
        try? FileManager.default.removeItem(at: Self.directory.appending(path: name))
    }

    /// Room for the file plus 1 GB, so a download never fills the device.
    private func hasRoom(for bytes: Int64) -> Bool {
        guard let free = DownloadHost.freeSpace(Self.directory) else { return true }
        return free >= bytes + 1_000_000_000
    }

    /// The poster, and for an Original its sidecar subtitles with real extensions. Failures are skipped.
    private func saveExtras(_ id: String, serverURL: String, token: String) async {
        guard let record = record(id) else { return }
        var poster: String?
        if let path = record.metadata.posterPath,
           let url = network.buildThumbnailURL(serverURL: serverURL, authToken: token, thumbPath: path, width: 600, height: 900),
           let data = await fetch(url, token: token) {
            poster = "\(id).poster.jpg"
            try? data.write(to: Self.directory.appending(path: "\(id).poster.jpg"), options: .atomic)
        }

        var subtitles: [DownloadRecord.SubtitleFile] = []
        if record.quality == StreamingQuality.original.rawValue {
            let streams = record.metadata.Media?.first { String($0.id) == record.sourceID }?.Part?.first?.Stream ?? []
            for (n, stream) in streams.enumerated() where stream.isSubtitle {
                guard let key = stream.key, let url = URL(string: serverURL + key),
                      let data = await fetch(url, token: token) else { continue }
                let ext = switch stream.codec?.lowercased() {
                case "subrip"?, nil: "srt"
                case "webvtt"?: "vtt"
                case let codec?: codec
                }
                let name = "\(id).sub\(n).\(ext)"
                guard (try? data.write(to: Self.directory.appending(path: name), options: .atomic)) != nil else { continue }
                subtitles.append(.init(
                    fileName: name, language: stream.languageCode ?? stream.language,
                    title: stream.displayTitle ?? stream.extendedDisplayTitle, codec: ext, isForced: stream.forced ?? false))
            }
        }
        // Deleted while these were fetched.
        guard self.record(id) != nil else { return removeFiles(id) }
        update(id) {
            $0.posterFileName = poster
            $0.subtitleFiles = subtitles
        }
    }

    /// A small authenticated GET with the token in a header, never the query.
    func fetch(_ url: URL, token: String) async -> Data? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.queryItems = components.queryItems?.filter { $0.name != "X-Plex-Token" }
        guard let clean = components.url else { return nil }
        var request = URLRequest(url: clean, timeoutInterval: 30)
        for (key, value) in network.downloadHeaders(authToken: token) { request.setValue(value, forHTTPHeaderField: key) }
        guard let (data, response) = try? await probe.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// Every file a record owns is named `<id>.<something>`: media, poster, subtitles, resume data.
    /// Off main: removing a multi-GB file held the UI for seconds.
    func removeFiles(_ id: String) {
        let directory = Self.directory
        Task.detached(priority: .utility) {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            for name in names where name.hasPrefix("\(id).") {
                try? FileManager.default.removeItem(at: directory.appending(path: name))
            }
        }
    }

    func record(_ id: String) -> DownloadRecord? {
        records.first { $0.id == id }
    }

    func update(_ id: String, save shouldSave: Bool = true, _ change: (inout DownloadRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        var record = records[index]
        change(&record)
        // Work still in flight when the user paused must not restart it.
        if records[index].state == .pausedByUser { record.state = .pausedByUser }
        guard record != records[index] else { return }
        records[index] = record
        if shouldSave { save() }
    }

    /// The server lost the conversion, so Retry queues a new one.
    private func forgetConversion(_ id: String) {
        update(id) {
            $0.queueItemID = nil
            $0.conversion = nil
        }
    }

    func set(_ id: String, _ state: DownloadState) {
        update(id) { $0.state = state }
    }

    func fail(_ id: String, _ reason: String) {
        set(id, .failed(reason: reason))
    }

    func save() {
        guard manifestReadable else { return }
        try? DownloadManifest(records: records).save(to: Self.manifestURL)
    }
}
