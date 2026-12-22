// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import BackgroundTasks
import Combine
import UIKit
import UserNotifications

/// Keeps `DeviceRecorder` running: wakes it with the app, and asks the system for time in
/// the background while something records. The system can refuse or end that time.
@MainActor
final class IOSRecordingActivity {
    static let shared = IOSRecordingActivity()
    private static let identifierPrefix = "com.gstudios.rivulet.recordings.activity"

    private let recorder = DeviceRecorder.shared
    private var task: BGContinuedProcessingTask?
    private var submitted = false
    private var progress: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    private var running: [DeviceRecording] { recorder.recordings.filter { $0.status == .recording } }

    func start() {
        guard cancellables.isEmpty else { return }
        recorder.wake()
        recorder.$recordings
            .map { $0.filter { $0.status == .recording }.map(\.id) }
            .removeDuplicates()
            // The publisher fires before the value is set.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.update() }
            .store(in: &cancellables)
        recorder.$plans
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { IOSRecordingReminders.replace(with: $0) }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                self?.recorder.wake()
                self?.update()
            }
            .store(in: &cancellables)
    }

    private func update() {
        guard let first = running.first else { return finish(success: true) }
        // A request can only be made from the foreground.
        guard task == nil, !submitted, UIApplication.shared.applicationState == .active else { return }
        let identifier = "\(Self.identifierPrefix).\(UUID().uuidString)"
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated { IOSRecordingActivity.shared.began(task) }
        }
        guard registered else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: String(localized: "Recording"), subtitle: first.title)
        request.strategy = .fail
        submitted = (try? BGTaskScheduler.shared.submit(request)) != nil
    }

    private func began(_ newTask: BGTask) {
        guard let newTask = newTask as? BGContinuedProcessingTask else { return newTask.setTaskCompleted(success: false) }
        newTask.expirationHandler = {
            Task { @MainActor in IOSRecordingActivity.shared.finish(success: false) }
        }
        task = newTask
        guard !running.isEmpty else { return finish(success: true) }
        // A task whose progress stands still is ended by the system.
        newTask.progress.totalUnitCount = 24 * 3600
        progress = Task { [weak newTask] in
            while !Task.isCancelled, let newTask {
                newTask.progress.completedUnitCount += 5
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func finish(success: Bool) {
        progress?.cancel()
        progress = nil
        task?.setTaskCompleted(success: success)
        task = nil
        submitted = false
    }
}

/// A notification shortly before each planned recording: iOS does not open an app by itself.
@MainActor
enum IOSRecordingReminders {
    private static let prefix = "recording."
    private static let lead: TimeInterval = 120

    static func allow() {
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }

    static func replace(with plans: [DeviceRecordingPlan]) {
        // An archive is fetched without the app.
        let requests = plans.filter { $0.archiveChannelId == nil }.compactMap(request)
        Task {
            let center = UNUserNotificationCenter.current()
            let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: old)
            for request in requests { try? await center.add(request) }
        }
    }

    private static func request(for plan: DeviceRecordingPlan) -> UNNotificationRequest? {
        guard let window = plan.window(openOrNextAt: Date()) else { return nil }
        let wait = window.start.addingTimeInterval(-lead).timeIntervalSinceNow
        guard wait > 0 else { return nil }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Open Rivulet to Record")
        content.body = String(localized: "\(plan.title) starts soon on \(plan.channelName).")
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        return UNNotificationRequest(identifier: prefix + plan.id, content: content,
                                     trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false))
    }
}
