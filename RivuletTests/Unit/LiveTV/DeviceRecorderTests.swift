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
