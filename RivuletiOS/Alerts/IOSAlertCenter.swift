// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import BackgroundTasks
import Combine
import UIKit
import UserNotifications

/// Keeps the alerts current: when the app comes forward, when follows or the guide change,
/// and a few times a day in the background, when iOS allows it.
@MainActor
final class IOSAlertCenter: ObservableObject {
    static let shared = IOSAlertCenter()
    static let sportKey = "alertsSport", releasesKey = "alertsReleases"
    private static let taskIdentifier = "com.gstudios.rivulet.alerts.refresh"
    private static let sportPrefix = "alert.sport.", releasePrefix = "alert.release.", newsPrefix = "alert.news."

    @Published private(set) var isAllowed = true
    @Published private(set) var sportAlerts: [PlannedAlert] = []

    private let center = UNUserNotificationCenter.current()
    private var cancellables = Set<AnyCancellable>()
    private var refreshing: Task<Void, Never>?

    private var wantsSport: Bool { UserDefaults.standard.object(forKey: Self.sportKey) as? Bool ?? true }
    private var wantsReleases: Bool { UserDefaults.standard.object(forKey: Self.releasesKey) as? Bool ?? true }

    /// Call while the app launches: iOS takes background task registrations only then.
    func start() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskIdentifier, using: .main) { task in
            MainActor.assumeIsolated { IOSAlertCenter.shared.runInBackground(task) }
        }
        let notifications = NotificationCenter.default
        notifications.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.scheduleBackgroundRun() }
            .store(in: &cancellables)
        Publishers.Merge3(
            notifications.publisher(for: UIApplication.didBecomeActiveNotification).map { _ in () },
            SportFollowStore.shared.objectWillChange.map { _ in () },
            LiveTVDataStore.shared.$isLoadingEPG.removeDuplicates().filter { !$0 }.map { _ in () })
            .debounce(for: .seconds(3), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.refresh() }
            .store(in: &cancellables)
    }

    /// Asks for permission, once the viewer follows something: at launch the question would mean nothing.
    func allow() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        await readPermission()
    }

    func readPermission() async {
        isAllowed = await center.notificationSettings().authorizationStatus != .denied
    }

    func refresh() {
        refreshing?.cancel()
        refreshing = Task { await update() }
    }

    private func update() async {
        let follows = SportFollowStore.shared
        if !follows.teams.isEmpty || !follows.competitions.isEmpty { await allow() }
        await updateSport()
        guard !Task.isCancelled else { return }
        await updateReleases()
    }

    // MARK: Sport

    private func updateSport() async {
        guard wantsSport else {
            sportAlerts = []
            return await replace(Self.sportPrefix, with: [])
        }
        let live = LiveTVDataStore.shared
        // Without the guide no channel is known: keep the alerts already planned.
        guard !live.epg.isEmpty else { return }
        let alerts = await SportAlertPlanner().alerts(follows: .shared, channels: live.channels, guide: live.epg)
        guard !Task.isCancelled else { return }
        sportAlerts = alerts.sorted { $0.date < $1.date }
        await replace(Self.sportPrefix, with: alerts)
    }

    // MARK: Releases

    private func updateReleases() async {
        guard wantsReleases else { return await replace(Self.releasePrefix, with: []) }
        let watch = ReleaseWatch.shared
        if watch.isDue() {
            let liked = await FavoritesFeed.load(from: Array(MediaProviderRegistry.shared.providers.values))
            guard !Task.isCancelled else { return }
            let titles = liked.compactMap(LikedTitle.init)
            if !titles.isEmpty {
                await allow()
                for alert in await watch.check(titles) { await add(alert, prefix: Self.newsPrefix) }
            }
        }
        guard !Task.isCancelled else { return }
        await replace(Self.releasePrefix, with: Array(watch.releaseDayAlerts().prefix(10)))
    }

    // MARK: Notifications

    private func replace(_ prefix: String, with alerts: [PlannedAlert]) async {
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: old)
        for alert in alerts { await add(alert, prefix: prefix) }
    }

    private func add(_ alert: PlannedAlert, prefix: String) async {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        let wait = max(alert.date.timeIntervalSinceNow, 1)
        try? await center.add(UNNotificationRequest(identifier: prefix + alert.id, content: content,
                                                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)))
    }

    // MARK: Background

    private func scheduleBackgroundRun() {
        let request = BGAppRefreshTaskRequest(identifier: Self.taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 4 * 3600)
        try? BGTaskScheduler.shared.submit(request)
    }

    private func runInBackground(_ task: BGTask) {
        scheduleBackgroundRun()
        let work = Task {
            await LiveTVDataStore.shared.refreshIfStale()
            await update()
            task.setTaskCompleted(success: !Task.isCancelled)
        }
        task.expirationHandler = { work.cancel() }
    }
}
