// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import Foundation

/// Records channels on this device, for sources whose server cannot. Runs while the app does:
/// the system may suspend it in the background, and what was recorded until then is kept.
@MainActor
final class DeviceRecorder: ObservableObject {
    /// What the recorder needs from the app, replaceable in tests.
    struct Environment {
        /// The stream to open for a channel id, with its headers. Nil when the channel is gone.
        var stream: (String) async throws -> (url: URL, headers: [String: String])?
        var capture: @Sendable (_ url: URL, _ headers: [String: String], _ file: URL, _ end: Date,
                                _ progress: @escaping @Sendable (Int64) -> Void) async throws -> Void
        var now: () -> Date = Date.init
    }

    static let shared = DeviceRecorder(
        directory: URL.applicationSupportDirectory.appending(path: "Recordings", directoryHint: .isDirectory),
        defaults: .standard,
        environment: Environment(
            stream: { channelId in
                let store = LiveTVDataStore.shared
                // Due right at launch, before the lineup is in.
                if !store.channels.contains(where: { $0.id == channelId }) { await store.loadChannels() }
                guard let channel = store.channels.first(where: { $0.id == channelId }),
                      let url = try await store.resolveStreamURL(for: channel) else { return nil }
                return (url, LiveTVClientIdentity.streamHeaders(for: channel))
            },
            capture: { url, headers, file, end, progress in
                try await LiveStreamCapture(url: url, headers: headers).record(to: file, until: end, progress: progress)
            }))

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
    }

    // MARK: Plans

    func schedule(_ plan: DeviceRecordingPlan) {
        plans = (plans.filter { $0.id != plan.id } + [plan]).sorted { $0.start < $1.start }
        wake()
    }

    /// Drops the plan, ending its recording if one runs.
    func cancel(_ plan: DeviceRecordingPlan) {
        let running = recordings.filter { $0.planId == plan.id && $0.status == .recording }
        plans.removeAll { $0.id == plan.id }
        running.forEach(stop)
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
    }

    func delete(_ recording: DeviceRecording) {
        stop(recording)
        recordings.removeAll { $0.id == recording.id }
        try? FileManager.default.removeItem(at: file(of: recording))
    }

    // MARK: Clock

    /// Starts what is due, then sleeps until the next window opens. Call at launch and on
    /// returning to the app: a suspended app misses its wake-up.
    func wake() {
        clock?.cancel()
        clock = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = self?.startDue() else { return }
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
            if window.start > now {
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
        guard let recording = recordings.first(where: { $0.id == id }), recording.status == .recording else { return }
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
