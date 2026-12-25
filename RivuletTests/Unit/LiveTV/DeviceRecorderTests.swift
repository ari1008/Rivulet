// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class DeviceRecorderTests: XCTestCase {
    private let suite = "DeviceRecorderTests"
    private var defaults: UserDefaults!
    private var directory: URL!
    private var now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        directory = FileManager.default.temporaryDirectory.appending(path: "DeviceRecorderTests-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }

    /// `capture` stands in for the network.
    private func recorder(capture: @escaping @Sendable (URL) async throws -> Void = { try Data("tv".utf8).write(to: $0) }) -> DeviceRecorder {
        DeviceRecorder(directory: directory, defaults: defaults, environment: .init(
            stream: { $0 == "gone" ? nil : (URL(string: "http://tv.example/1.ts")!, [:]) },
            capture: { _, _, file, _, _ in try await capture(file) },
            now: { [unowned self] in now }))
    }

    private func plan(channel: String = "c", in minutes: Double = 0, weekdays: Set<Int> = []) -> DeviceRecordingPlan {
        DeviceRecordingPlan(channelId: channel, channelName: "C", title: "T", start: now.addingTimeInterval(minutes * 60),
                            minutes: 60, weekdays: weekdays)
    }

    private func settled(_ recorder: DeviceRecorder) async throws -> DeviceRecording? {
        for _ in 0..<200 where recorder.recordings.first?.status == .recording { try await Task.sleep(for: .milliseconds(5)) }
        return recorder.recordings.first
    }

    func test_aDuePlanIsRecordedOnce() async throws {
        let recorder = recorder()
        recorder.schedule(plan())
        recorder.startDue()
        let recording = try await settled(recorder)
        XCTAssertEqual(recording?.status, .completed)
        XCTAssertEqual(recording?.bytes, 2)
        XCTAssertTrue(recorder.plans.isEmpty)
        recorder.startDue()
        XCTAssertEqual(recorder.recordings.count, 1)
    }

    func test_aFuturePlanWaits() {
        let recorder = recorder()
        recorder.schedule(plan(in: 0.5))
        XCTAssertEqual(recorder.startDue(), 30)
        XCTAssertTrue(recorder.recordings.isEmpty)
    }

    func test_aRepeatStoppedEarlyDoesNotRestartToday() async throws {
        let recorder = recorder { _ in try await Task.sleep(for: .seconds(60)) }
        recorder.schedule(plan(weekdays: Set(1...7)))
        recorder.startDue()
        recorder.stop(try XCTUnwrap(recorder.recordings.first))
        recorder.startDue()
        XCTAssertEqual(recorder.recordings.map(\.status), [.stopped])
        now.addTimeInterval(24 * 3600)
        recorder.startDue()
        XCTAssertEqual(recorder.recordings.map(\.status), [.recording, .stopped])
        recorder.recordings.forEach(recorder.stop)
    }

    func test_aRecordingCutByAQuitResumesInItsWindow() throws {
        let first = recorder { _ in try await Task.sleep(for: .seconds(60)) }
        first.schedule(plan())
        first.startDue()
        // The app is closed here: a new recorder reads what was saved.
        let second = recorder { _ in try await Task.sleep(for: .seconds(60)) }
        XCTAssertEqual(second.recordings.map(\.status), [.interrupted])
        now.addTimeInterval(600)
        second.startDue()
        XCTAssertEqual(second.recordings.map(\.status), [.recording, .interrupted])
        second.recordings.forEach(second.stop)
        first.recordings.forEach(first.stop)
    }

    func test_failuresSayWhy() async throws {
        let refused = recorder { _ in throw LiveStreamCapture.Failure.refused(403) }
        refused.schedule(plan())
        refused.startDue()
        let recording = try await settled(refused)
        XCTAssertEqual(recording?.status, .failed)
        XCTAssertEqual(recording?.problem?.contains("403"), true)

        refused.schedule(plan(channel: "gone"))
        refused.startDue()
        let gone = try await settled(refused)
        XCTAssertEqual(gone?.status, .failed)
        XCTAssertNotNil(gone?.problem)
    }

    // MARK: Archive

    private final class Downloads: ArchiveDownloading {
        var onEvent: (ArchiveDownloadEvent) -> Void = { _ in }
        var started: [(id: String, url: URL?, date: Date)] = []
        var active: Set<String> = []

        func start(_ request: URLRequest, id: String, notBefore date: Date) {
            started.append((id, request.url, date))
            active.insert(id)
        }
        func cancel(id: String) async { active.remove(id) }
        func activeIDs() async -> Set<String> { active }

        func end(_ event: ArchiveDownloadEvent, _ id: String) {
            active.remove(id)
            onEvent(event)
        }
    }

    private func archiving(_ downloads: Downloads, isGone: Bool = false) -> DeviceRecorder {
        DeviceRecorder(directory: directory, defaults: defaults, environment: .init(
            stream: { _ in XCTFail("an archive plan is not recorded live"); return nil },
            capture: { _, _, _, _, _ in },
            now: { [unowned self] in now },
            archive: { id, _ in isGone ? nil : URLRequest(url: URL(string: "http://tv.example/archive/\(id).ts")!) },
            downloads: downloads))
    }

    private func archivePlan(in minutes: Double = 0, weekdays: Set<Int> = []) -> DeviceRecordingPlan {
        var plan = plan(in: minutes, weekdays: weekdays)
        plan.archiveChannelId = "copy"
        return plan
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(condition())
    }

    func test_anArchivePlanIsHandedOverAheadAndFetchedAfterTheEnd() async throws {
        let downloads = Downloads(), recorder = archiving(downloads)
        recorder.schedule(archivePlan(in: 30))
        try await until { downloads.started.count == 1 }
        XCTAssertEqual(downloads.started[0].url?.lastPathComponent, "copy.ts")
        XCTAssertGreaterThan(downloads.started[0].date, now.addingTimeInterval(90 * 60))
        XCTAssertTrue(recorder.visibleRecordings.isEmpty, "the plan stands for it until it is over")

        now.addTimeInterval(100 * 60)
        recorder.startDue()
        XCTAssertTrue(recorder.plans.isEmpty)
        let recording = try XCTUnwrap(recorder.visibleRecordings.first)
        try Data("tv".utf8).write(to: recorder.file(of: recording))
        downloads.end(.finished(id: recording.id), recording.id)
        XCTAssertEqual(recorder.recordings.map(\.status), [.completed])
        XCTAssertEqual(recorder.recordings.first?.bytes, 2)
        await recorder.askArchives()
        XCTAssertEqual(downloads.started.count, 1)
    }

    func test_anArchiveFinishedWhileTheAppWasClosedIsFound() async throws {
        let downloads = Downloads(), first = archiving(downloads)
        first.schedule(archivePlan())
        try await until { downloads.started.count == 1 }
        try Data("tv".utf8).write(to: first.file(of: first.recordings[0]))
        let second = archiving(Downloads())
        XCTAssertEqual(second.recordings.map(\.status), [.archiving])
        await second.askArchives()
        XCTAssertEqual(second.recordings.map(\.status), [.completed])
    }

    func test_anArchiveThatFailsIsAskedAgainThenSaysWhy() async throws {
        let downloads = Downloads(), recorder = archiving(downloads)
        recorder.schedule(archivePlan())
        for attempt in 1...4 {
            try await until { downloads.started.count == attempt }
            downloads.end(.failed(id: downloads.started[0].id, problem: "busy"), downloads.started[0].id)
        }
        XCTAssertEqual(recorder.recordings.map(\.status), [.failed])
        XCTAssertEqual(recorder.recordings.first?.problem, "busy")
        recorder.retry(recorder.recordings[0])
        try await until { downloads.started.count == 5 }
    }

    func test_cancellingAnArchivePlanDropsItsDownload() async throws {
        let downloads = Downloads(), recorder = archiving(downloads)
        recorder.schedule(archivePlan(in: 30))
        try await until { downloads.started.count == 1 }
        recorder.cancel(recorder.plans[0])
        XCTAssertTrue(recorder.recordings.isEmpty)
        try await until { downloads.active.isEmpty }
    }

    func test_aRepeatingArchivePlanAsksForItsNextAiring() async throws {
        let downloads = Downloads(), recorder = archiving(downloads)
        recorder.schedule(archivePlan(weekdays: Set(1...7)))
        try await until { downloads.started.count == 1 }
        now.addTimeInterval(61 * 60)
        downloads.end(.finished(id: downloads.started[0].id), downloads.started[0].id)
        try await until { downloads.started.count == 2 }
        XCTAssertEqual(recorder.recordings.map(\.status), [.archiving, .completed])
        XCTAssertEqual(recorder.plans.count, 1)
    }

    func test_onlyATransportStreamIsKept() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "a")
        let packet = [0x47] + [UInt8](repeating: 0, count: 187)
        // Cut inside a packet, as providers do.
        try Data((0..<6).flatMap { _ in packet }.dropFirst(100)).write(to: file)
        XCTAssertNoThrow(try ArchiveDownloads.check(file, status: 206))
        XCTAssertThrowsError(try ArchiveDownloads.check(file, status: 403))
        try Data(String(repeating: "<html>G", count: 200).utf8).write(to: file)
        XCTAssertThrowsError(try ArchiveDownloads.check(file, status: 200))
    }

    func test_plansSavedBeforeArchivesStillLoad() throws {
        let saved = try JSONEncoder().encode([plan(in: 30)])
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("archiveChannelId"))
        XCTAssertNil(try JSONDecoder().decode([DeviceRecordingPlan].self, from: saved)[0].archiveChannelId)
    }

    // MARK: Copies of a server's recordings

    private func finished(_ id: String = "7", bytes: Int64? = 3) -> LiveTVScheduledRecording {
        var recording = LiveTVScheduledRecording(
            id: id, sourceId: "dispatcharr:test", title: "Match", subtitle: nil, startTime: now.addingTimeInterval(-7200),
            endTime: now.addingTimeInterval(-3600), status: .completed, channelName: "Canal", programGuid: nil, ruleId: nil, posterURL: nil)
        recording.finished = .init(state: .ready, plannedLength: 3600, bytes: bytes)
        return recording
    }

    private func copying(_ downloads: Downloads, watch: Duration = .seconds(60), isGone: Bool = false) -> DeviceRecorder {
        DeviceRecorder(directory: directory, defaults: defaults, environment: .init(
            stream: { _ in nil }, capture: { _, _, _, _, _ in }, now: { [unowned self] in now },
            server: { server in
                guard !isGone else { return nil }
                var request = URLRequest(url: URL(string: "http://mac.test/\(server.recordingId)/file/")!)
                request.setValue("secret-key", forHTTPHeaderField: "X-API-Key")
                return request
            },
            downloads: downloads, watch: watch))
    }

    func test_aServersRecordingIsCopiedOnce_andSavedWithoutTheKey() async throws {
        let downloads = Downloads(), recorder = copying(downloads), match = finished()
        recorder.download(match)
        recorder.download(match)
        try await until { downloads.started.count == 1 }
        XCTAssertEqual(recorder.recordings.count, 1)
        let id = downloads.started[0].id
        downloads.onEvent(.progress(id: id, bytes: 1, total: 4))
        XCTAssertEqual(recorder.copy(of: match)?.share, 0.25)

        try Data("mkv!".utf8).write(to: recorder.file(of: recorder.recordings[0]))
        downloads.end(.finished(id: id), id)
        let copy = try XCTUnwrap(recorder.copy(of: match))
        XCTAssertEqual(copy.status, .completed)
        XCTAssertTrue(copy.isPlayable)
        XCTAssertEqual(copy.bytes, 4)
        XCTAssertEqual(recorder.file(of: copy).pathExtension, "mkv")
        recorder.download(match)
        XCTAssertEqual(recorder.recordings.count, 1)

        let saved = String(decoding: try XCTUnwrap(defaults.data(forKey: "liveTVDeviceRecordings")), as: UTF8.self)
        XCTAssertTrue(saved.contains("Match"))
        XCTAssertFalse(saved.contains("secret-key"))
        XCTAssertFalse(saved.contains("mac.test"))
        // A server set up anew gives the same number to another recording.
        var other = finished()
        other = LiveTVScheduledRecording(id: other.id, sourceId: other.sourceId, title: "Autre", subtitle: nil, startTime: now,
                                         endTime: now, status: .completed, channelName: nil, programGuid: nil, ruleId: nil, posterURL: nil)
        XCTAssertNil(recorder.copy(of: other))
    }

    func test_aCopyThatFailsSaysWhyAtOnce_andCanBeAskedAgain() async throws {
        let downloads = Downloads(), recorder = copying(downloads), match = finished()
        recorder.download(match)
        try await until { downloads.started.count == 1 }
        let id = downloads.started[0].id
        downloads.end(.failed(id: id, problem: "off"), id)
        XCTAssertEqual(recorder.copy(of: match)?.status, .failed)
        XCTAssertEqual(recorder.copy(of: match)?.problem, "off")
        recorder.download(match)
        try await until { downloads.started.count == 2 }
        XCTAssertEqual(downloads.started[1].id, id)
        XCTAssertEqual(recorder.recordings.count, 1)
    }

    func test_aServerThatGoesSilentFailsTheCopy() async throws {
        let downloads = Downloads(), recorder = copying(downloads, watch: .milliseconds(5)), match = finished()
        recorder.download(match)
        downloads.onEvent(.progress(id: recorder.recordings[0].id, bytes: 1, total: 4))
        for _ in 0..<400 where recorder.copy(of: match)?.status == .archiving { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(recorder.copy(of: match)?.status, .failed)
        XCTAssertEqual(recorder.copy(of: match)?.problem, DispatcharrDVRError.unreachable.localizedDescription)
        XCTAssertEqual(recorder.copy(of: match)?.isPlayable, false)
        try await until { downloads.active.isEmpty }
    }

    func test_cancellingACopyLeavesNothing() async throws {
        let downloads = Downloads(), recorder = copying(downloads), match = finished()
        recorder.download(match)
        try await until { downloads.started.count == 1 }
        recorder.delete(try XCTUnwrap(recorder.copy(of: match)))
        XCTAssertTrue(recorder.recordings.isEmpty)
        try await until { downloads.active.isEmpty }
        // It had just arrived: the file goes too.
        let file = directory.appending(path: downloads.started[0].id)
        try Data("mkv".utf8).write(to: file)
        downloads.end(.finished(id: downloads.started[0].id), downloads.started[0].id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func test_aCopyGoesOnAfterARelaunch() async throws {
        let downloads = Downloads(), first = copying(downloads), match = finished()
        first.download(match)
        try await until { downloads.started.count == 1 }
        // Still arriving: not asked twice.
        let second = copying(downloads)
        await second.askArchives()
        XCTAssertEqual(downloads.started.count, 1)
        // Lost with the app: asked again.
        let third = copying(Downloads())
        XCTAssertEqual(third.copy(of: match)?.status, .archiving)
        // Finished while it was closed.
        try Data("mkv".utf8).write(to: first.file(of: first.recordings[0]))
        await third.askArchives()
        XCTAssertEqual(third.copy(of: match)?.status, .completed)
    }

    func test_aCopyNeedsRoomAndItsSource() async throws {
        let free = DownloadHost.freeSpace
        defer { DownloadHost.freeSpace = free }
        DownloadHost.freeSpace = { _ in 1_500_000_000 }
        let downloads = Downloads(), recorder = copying(downloads), match = finished(bytes: 600_000_000)
        recorder.download(match)
        try await until { recorder.copy(of: match)?.status == .failed }
        XCTAssertEqual(recorder.copy(of: match)?.problem, DownloadRules.noSpaceReason)
        XCTAssertTrue(downloads.started.isEmpty)

        let gone = copying(downloads, isGone: true), other = finished("8")
        gone.download(other)
        try await until { gone.copy(of: other)?.status == .failed }
    }

    func test_onlyAMatroskaFileIsKeptFromAServer() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "a")
        try Data([0x1A, 0x45, 0xDF, 0xA3, 0]).write(to: file)
        XCTAssertNoThrow(try ServerCopyProblem.check(file, status: 200))
        for status in [401, 403, 404, 503] { XCTAssertThrowsError(try ServerCopyProblem.check(file, status: status)) }
        try Data("#EXTM3U".utf8).write(to: file)
        XCTAssertThrowsError(try ServerCopyProblem.check(file, status: 200))
        XCTAssertEqual(ServerCopyProblem.text(of: URLError(.cannotConnectToHost)), DispatcharrDVRError.unreachable.localizedDescription)
    }

    func test_recordingsSavedBeforeCopiesStillLoad() throws {
        let old = #"[{"id":"A","planId":"p","channelName":"C","title":"T","windowStart":0,"startedAt":0,"status":"completed","bytes":5},"#
            + #"{"id":"B","planId":"p","channelName":"C","title":"T","windowStart":0,"startedAt":0,"status":"archiving","bytes":0,"#
            + #""archive":{"channelId":"c","end":60,"failures":1}}]"#
        defaults.set(Data(old.utf8), forKey: "liveTVDeviceRecordings")
        let recordings = recorder().recordings
        XCTAssertEqual(recordings.map(\.fileName), ["A.ts", "B.ts"])
        XCTAssertNil(recordings[0].server)
        XCTAssertEqual(recordings[1].archive?.failures, 1)
    }

    func test_deletingRemovesTheFile() async throws {
        let recorder = recorder()
        recorder.schedule(plan())
        recorder.startDue()
        let finished = try await settled(recorder)
        let recording = try XCTUnwrap(finished)
        let file = recorder.file(of: recording)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        recorder.delete(recording)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(recorder.recordings.isEmpty)
    }
}
