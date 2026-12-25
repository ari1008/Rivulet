// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import Foundation

/// Records channels on this device, for sources whose server cannot. A channel whose archive answers is
/// fetched from it once the programme is over, by the system, app open or not. Any other is recorded live
/// while the app runs: the system may suspend it in the background, and what was recorded until then is kept.
/// What a server recorded can be copied here too, to play without it.
@MainActor
final class DeviceRecorder: ObservableObject {
    /// What the recorder needs from the app, replaceable in tests.
    struct Environment {
        /// The stream to open for a channel id, with its headers. Nil when the channel is gone.
        var stream: (String) async throws -> (url: URL, headers: [String: String])?
        var capture: @Sendable (_ url: URL, _ headers: [String: String], _ file: URL, _ end: Date,
                                _ progress: @escaping @Sendable (Int64) -> Void) async throws -> Void
        var now: () -> Date = Date.init
        /// The address of a span in a channel's archive. Nil when the channel is gone or keeps none.
        var archive: (String, DateInterval) async throws -> URLRequest? = { _, _ in nil }
        /// The file of a server's recording. Nil when the source is gone.
        var server: (DeviceRecording.ServerRecording) async throws -> URLRequest? = { _ in nil }
        var downloads: (any ArchiveDownloading)?
        /// How often a copy from a server is looked after.
        var watch: Duration = .seconds(5)
    }

    private static let sharedDirectory = URL.applicationSupportDirectory.appending(path: "Recordings", directoryHint: .isDirectory)
    static let shared = DeviceRecorder(
        directory: sharedDirectory,
        defaults: .standard,
        environment: Environment(
            stream: { channelId in
                guard let channel = await channel(channelId),
                      let url = try await LiveTVDataStore.shared.resolveStreamURL(for: channel) else { return nil }
                return (url, LiveTVClientIdentity.streamHeaders(for: channel))
            },
            capture: { url, headers, file, end, progress in
                try await LiveStreamCapture(url: url, headers: headers).record(to: file, until: end, progress: progress)
            },
            archive: { channelId, span in
                guard let channel = await channel(channelId) else {
                    // An empty lineup is a source that did not answer, not a channel that is gone.
                    if !LiveTVDataStore.shared.hasChannels { throw URLError(.notConnectedToInternet) }
                    return nil
                }
                guard var request = channel.archiveRequest(for: span, now: Date()) else { return nil }
                followCellularSetting(&request)
                return request
            },
            server: { recording in
                let store = LiveTVDataStore.shared
                if !store.hasSource(id: recording.sourceId) { await store.loadChannels() }
                guard store.hasSource(id: recording.sourceId) else {
                    // At launch the sources can come later than this.
                    if !store.hasChannels { throw URLError(.notConnectedToInternet) }
                    return nil
                }
                guard var request = await store.recordedFile(recording.recordingId, on: recording.sourceId) else { return nil }
                followCellularSetting(&request)
                return request
            },
            downloads: ArchiveDownloads(directory: sharedDirectory)))

    /// A match is several gigabytes: the Downloads setting decides.
    private static func followCellularSetting(_ request: inout URLRequest) {
        let cellular = UserDefaults.standard.bool(forKey: DownloadTransfer.cellularKey)
        request.allowsCellularAccess = cellular
        request.allowsExpensiveNetworkAccess = cellular
    }

    /// Due right at launch, a recording can come before the lineup.
    private static func channel(_ id: String) async -> UnifiedChannel? {
        let store = LiveTVDataStore.shared
        if store.channel(withId: id) == nil { await store.loadChannels() }
        return store.channel(withId: id)
    }

    @Published private(set) var plans: [DeviceRecordingPlan] { didSet { save(plans, Self.plansKey) } }
    /// Newest first.
    @Published private(set) var recordings: [DeviceRecording] { didSet { save(recordings, Self.recordingsKey) } }

    private static let plansKey = "liveTVDeviceRecordingPlans"
    private static let recordingsKey = "liveTVDeviceRecordings"

    private let directory: URL
    private let defaults: UserDefaults
    private let environment: Environment
    private var captures: [String: Task<Void, Never>] = [:]
    private var clock: Task<Void, Never>?
    private var isAsking = false
    private var asksAgain = false
    private var watcher: Task<Void, Never>?
    /// Looks in a row at which nothing had arrived from a server.
    private var quietLooks = 0

    /// Providers finish writing an archive a little after the programme.
    private static let archiveDelay: TimeInterval = 120
    private static let archiveRetryDelay: TimeInterval = 600
    private static let archiveAttempts = 4
    /// A minute, counted in looks: a suspended app would misread the time.
    private static let quietLimit = 12

    init(directory: URL, defaults: UserDefaults, environment: Environment) {
        self.directory = directory
        self.defaults = defaults
        self.environment = environment
        plans = Self.load(Self.plansKey, defaults)
        // Whatever was still running when the app last closed was cut there.
        recordings = Self.load(Self.recordingsKey, defaults).map { (recording: DeviceRecording) in
            guard recording.status == .recording else { return recording }
            var cut = recording
            cut.status = .interrupted
            return cut
        }
        environment.downloads?.onEvent = { [weak self] in self?.handle($0) }
    }

    // MARK: Plans

    func schedule(_ plan: DeviceRecordingPlan) {
        dropUpcoming(plan)
        plans = (plans.filter { $0.id != plan.id } + [plan]).sorted { $0.start < $1.start }
        wake()
    }

    /// Drops the plan, ending its recording if one runs.
    func cancel(_ plan: DeviceRecordingPlan) {
        let running = recordings.filter { $0.planId == plan.id && $0.status == .recording }
        plans.removeAll { $0.id == plan.id }
        running.forEach(stop)
        dropUpcoming(plan)
        wake()
    }

    func plan(for program: UnifiedProgram) -> DeviceRecordingPlan? {
        plans.first { $0.covers(program) }
    }

    /// The guide programmes a plan records, for the guide's marks.
    func programIds(in guide: [String: [UnifiedProgram]]) -> Set<String> {
        Set(plans.flatMap { plan in (guide[plan.channelId] ?? []).filter { plan.covers($0) }.map(\.id) })
    }

    // MARK: Recordings

    func file(of recording: DeviceRecording) -> URL { directory.appending(path: recording.fileName) }

    func stop(_ recording: DeviceRecording) {
        settle(recording.id, as: .stopped)
        captures.removeValue(forKey: recording.id)?.cancel()
        if recording.status == .archiving { cancelDownloads([recording.id]) }
    }

    func delete(_ recording: DeviceRecording) {
        stop(recording)
        recordings.removeAll { $0.id == recording.id }
        try? FileManager.default.removeItem(at: file(of: recording))
    }

    /// Asks the archive or the server again for a recording that failed.
    func retry(_ recording: DeviceRecording) {
        guard recording.status == .failed, recording.canRetry else { return }
        update(recording.id) {
            $0.status = .archiving
            $0.problem = nil
            $0.archive?.failures = 0
            $0.bytes = 0
        }
        quietLooks = 0
        wake()
    }

    /// Recordings to show as such: what a plan still waits for is shown by the plan.
    var visibleRecordings: [DeviceRecording] { recordings.filter { !isUpcoming($0) } }

    // MARK: Copies of a server's recordings

    /// This device's copy of a server's recording: asked for, arriving, here or failed.
    func copy(of recording: LiveTVScheduledRecording) -> DeviceRecording? {
        recordings.first {
            $0.server?.sourceId == recording.sourceId && $0.server?.recordingId == recording.id
                // A server set up anew counts from 1 again.
                && $0.windowStart == recording.startTime
        }
    }

    /// Copies a finished recording here, by the system, app open or not. One already here or on its way isn't asked twice.
    func download(_ recording: LiveTVScheduledRecording) {
        if let copy = copy(of: recording) { return retry(copy) }
        let id = "\(UUID().uuidString).mkv"
        recordings.insert(DeviceRecording(
            id: id, planId: id, channelName: recording.channelName ?? "", title: recording.title,
            windowStart: recording.startTime, startedAt: recording.startTime, status: .archiving,
            server: .init(sourceId: recording.sourceId, recordingId: recording.id, size: recording.finished?.bytes)), at: 0)
        quietLooks = 0
        wake()
    }

    /// The system waits days for a server that went off. While the app runs, a minute of silence says so.
    private func watchCopies() {
        guard watcher == nil, isCopying else { return }
        quietLooks = 0
        watcher = Task { [weak self] in
            while let self, isCopying, !Task.isCancelled {
                quietLooks += 1
                if quietLooks > Self.quietLimit {
                    let copies = recordings.filter { $0.server != nil && $0.status == .archiving }.map(\.id)
                    for id in copies {
                        update(id) { $0.bytes = 0 }
                        settle(id, as: .failed, problem: DispatcharrDVRError.unreachable.localizedDescription)
                    }
                    cancelDownloads(copies)
                    break
                }
                await askArchives()
                try? await Task.sleep(for: environment.watch)
            }
            self?.watcher = nil
        }
    }

    private var isCopying: Bool { recordings.contains { $0.server != nil && $0.status == .archiving } }

    /// Room for the file plus 1 GB, as for the other downloads.
    private func hasRoom(for size: Int64) -> Bool {
        guard let free = DownloadHost.freeSpace(directory) else { return true }
        return free >= size + 1_000_000_000
    }

    // MARK: Archive

    private func isUpcoming(_ recording: DeviceRecording) -> Bool {
        recording.status == .archiving && (recording.archive?.end ?? .distantPast) > environment.now()
    }

    private func dropUpcoming(_ plan: DeviceRecordingPlan) {
        let upcoming = recordings.filter { $0.planId == plan.id && isUpcoming($0) }.map(\.id)
        guard !upcoming.isEmpty else { return }
        recordings.removeAll { upcoming.contains($0.id) }
        cancelDownloads(upcoming)
    }

    private func cancelDownloads(_ ids: [String]) {
        guard let downloads = environment.downloads else { return }
        Task { for id in ids { await downloads.cancel(id: id) } }
    }

    /// Hands the system every archive recording it does not have yet: new ones, failed ones, and those lost with a crash.
    func askArchives() async {
        guard let downloads = environment.downloads, recordings.contains(where: { $0.status == .archiving }) else { return }
        guard !isAsking else { return asksAgain = true }
        isAsking = true
        defer { isAsking = false }
        repeat {
            asksAgain = false
            let active = await downloads.activeIDs()
            for recording in recordings where recording.status == .archiving && !active.contains(recording.id) {
                await ask(downloads, for: recording)
            }
        } while asksAgain
    }

    private func ask(_ downloads: any ArchiveDownloading, for recording: DeviceRecording) async {
        // Finished while the app was closed.
        if FileManager.default.fileExists(atPath: file(of: recording).path) { return settle(recording.id, as: .completed) }
        do {
            try prepareDirectory()
            if let server = recording.server, !hasRoom(for: server.size ?? 0) {
                return settle(recording.id, as: .failed, problem: DownloadRules.noSpaceReason)
            }
            let request = try await request(for: recording)
            // Cancelled in the meantime.
            guard recordings.contains(where: { $0.id == recording.id && $0.status == .archiving }) else { return }
            guard let request else {
                return settle(recording.id, as: .failed, problem: recording.server == nil
                    ? String(localized: "The channel is no longer in your sources.")
                    : String(localized: "This recording's Dispatcharr is no longer in your sources."))
            }
            guard let archive = recording.archive else {
                return downloads.start(request, id: recording.id, notBefore: environment.now())
            }
            let ready = archive.end.addingTimeInterval(Self.archiveDelay)
            let retry = environment.now().addingTimeInterval(archive.failures == 0 ? 0 : Self.archiveRetryDelay)
            downloads.start(request, id: recording.id, notBefore: max(ready, retry))
        } catch {
            // The source did not answer: the next wake asks again.
        }
    }

    private func request(for recording: DeviceRecording) async throws -> URLRequest? {
        if let server = recording.server { return try await environment.server(server) }
        guard let archive = recording.archive else { return nil }
        return try await environment.archive(archive.channelId, DateInterval(start: recording.windowStart, end: archive.end))
    }

    private func handle(_ event: ArchiveDownloadEvent) {
        switch event {
        case .progress(let id, let bytes, let total):
            if DeviceRecording.isServerCopy(id: id) { quietLooks = 0 }
            update(id) {
                guard $0.status == .archiving else { return }
                $0.bytes = bytes
                if let total { $0.server?.size = total }
            }
        case .finished(let id):
            quietLooks = 0
            guard recordings.contains(where: { $0.id == id }) else {
                // Deleted while it was arriving.
                try? FileManager.default.removeItem(at: directory.appending(path: DeviceRecording.fileName(id: id)))
                return
            }
            settle(id, as: .completed)
            // A repeating plan hands over its next airing.
            wake()
        case .failed(let id, let problem):
            update(id) { $0.archive?.failures += 1; $0.bytes = 0 }
            guard let recording = recordings.first(where: { $0.id == id }) else { return }
            if recording.server != nil { return settle(id, as: .failed, problem: problem) }
            guard let archive = recording.archive else { return }
            if archive.failures >= Self.archiveAttempts { settle(id, as: .failed, problem: problem) }
            wake()
        }
    }

    // MARK: Clock

    /// Starts what is due, then sleeps until the next window opens. Call at launch and on
    /// returning to the app: a suspended app misses its wake-up.
    func wake() {
        watchCopies()
        clock?.cancel()
        clock = Task { [weak self] in
            while !Task.isCancelled {
                let wait = self?.startDue()
                // On its own: a new wake cancels this clock, not a question already asked.
                Task { await self?.askArchives() }
                guard let wait else { return }
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    /// Starts each open window not yet recorded. Returns the seconds until the next one, nil when none is left.
    @discardableResult
    func startDue() -> TimeInterval? {
        let now = environment.now()
        if plans.contains(where: { $0.window(openOrNextAt: now) == nil }) {
            plans.removeAll { $0.window(openOrNextAt: now) == nil }
        }
        var opening: Date?
        for plan in plans {
            guard let window = plan.window(openOrNextAt: now) else { continue }
            if let archiveChannelId = plan.archiveChannelId {
                if plan.finishedWindow != window.start { expect(plan, window, from: archiveChannelId) }
                opening = min(opening ?? window.end, window.end)
            } else if window.start > now {
                opening = min(opening ?? window.start, window.start)
            } else {
                if plan.finishedWindow != window.start, !isRecording(plan) { begin(plan, window) }
                opening = min(opening ?? window.end, window.end)
            }
        }
        // Never past a minute, so a changed system clock is noticed.
        return opening.map { min(max($0.timeIntervalSince(now), 1), 60) }
    }

    private func isRecording(_ plan: DeviceRecordingPlan) -> Bool {
        recordings.contains { $0.planId == plan.id && $0.status == .recording }
    }

    private func expect(_ plan: DeviceRecordingPlan, _ window: DateInterval, from archiveChannelId: String) {
        guard !recordings.contains(where: { $0.planId == plan.id && $0.windowStart == window.start && $0.status == .archiving }) else { return }
        recordings.insert(DeviceRecording(planId: plan.id, channelName: plan.channelName, title: plan.title,
                                          windowStart: window.start, startedAt: window.start, status: .archiving,
                                          archive: .init(channelId: archiveChannelId, end: window.end)), at: 0)
    }

    private func begin(_ plan: DeviceRecordingPlan, _ window: DateInterval) {
        let recording = DeviceRecording(planId: plan.id, channelName: plan.channelName, title: plan.title,
                                        windowStart: window.start, startedAt: environment.now())
        recordings.insert(recording, at: 0)
        captures[recording.id] = Task { [weak self] in await self?.capture(recording, plan.channelId, until: window.end) }
    }

    private func capture(_ recording: DeviceRecording, _ channelId: String, until end: Date) async {
        do {
            try prepareDirectory()
            guard let stream = try await environment.stream(channelId) else {
                return settle(recording.id, as: .failed, problem: String(localized: "The channel is no longer in your sources."))
            }
            let channel = LiveTVDataStore.shared.channel(withId: channelId)
            let user = NSObject()
            if let channel, !channel.sourceType.followsServer { await SubscriptionLine.shared.take(for: user) }
            defer { SubscriptionLine.shared.release(user) }
            try await environment.capture(stream.url, stream.headers, file(of: recording), end) { [weak self] bytes in
                Task { @MainActor in self?.update(recording.id) { $0.bytes = max($0.bytes, bytes) } }
            }
            settle(recording.id, as: .completed)
        } catch {
            guard !Task.isCancelled else { return }
            settle(recording.id, as: .failed, problem: error.localizedDescription)
        }
        captures[recording.id] = nil
    }

    /// Ends a running recording, and its plan's window with it. One already settled keeps how it ended.
    private func settle(_ id: String, as status: DeviceRecording.Status, problem: String? = nil) {
        guard let recording = recordings.first(where: { $0.id == id }),
              recording.status == .recording || recording.status == .archiving else { return }
        update(id) {
            $0.status = status
            $0.endedAt = environment.now()
            $0.problem = problem
            $0.bytes = max($0.bytes, size(of: $0))
        }
        guard let index = plans.firstIndex(where: { $0.id == recording.planId }) else { return }
        if plans[index].weekdays.isEmpty { plans.remove(at: index) } else { plans[index].finishedWindow = recording.windowStart }
    }

    private func update(_ id: String, _ change: (inout DeviceRecording) -> Void) {
        guard let index = recordings.firstIndex(where: { $0.id == id }) else { return }
        change(&recordings[index])
    }

    // MARK: Storage

    private func size(of recording: DeviceRecording) -> Int64 {
        Int64((try? file(of: recording).resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }

    /// Recordings are large and can be made again: they stay out of backups.
    private func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var directory = directory
        try directory.setResourceValues(values)
    }

    private func save(_ value: some Encodable, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    private static func load<Value: Decodable>(_ key: String, _ defaults: UserDefaults) -> [Value] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Value].self, from: $0) } ?? []
    }
}
