// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import ActivityKit
import BackgroundTasks
import Combine
import UIKit
import WidgetKit

/// Keeps matches on the Lock Screen: those the viewer asked for, and their teams' when the app opens
/// during one. There is no server to push scores, so the app reads them itself, for as long as iOS
/// lets it run; past that the activity says how old its score is.
@MainActor
final class IOSLiveScores: ObservableObject {
    static let shared = IOSLiveScores()
    static let teamsKey = "liveScoreForTeams"
    static let widgetKind = "teams"
    private static let offeredKey = "liveScoresOffered"
    private static let taskPrefix = "com.gstudios.rivulet.scores.activity"
    /// A match can be put up this long before it starts: iOS ends an activity after eight hours.
    static let lead: TimeInterval = 4 * 3600
    private static let pace: Duration = .seconds(30)

    /// The events now on the Lock Screen.
    @Published private(set) var followed: Set<String> = []

    private typealias MatchActivity = Activity<MatchActivityAttributes>
    private let directory = SportsDirectory(http: SportsHTTP(reusesOldAnswers: false))
    private let store = TeamWidgetStore()
    private let defaults = UserDefaults.standard
    private var loop: Task<Void, Never>?
    private var background: BGContinuedProcessingTask?
    private var isAskingForBackground = false
    private var cancellables = Set<AnyCancellable>()

    private var running: [MatchActivity] { MatchActivity.activities.filter { $0.activityState == .active || $0.activityState == .stale } }
    private var wantsTeams: Bool { defaults.object(forKey: Self.teamsKey) as? Bool ?? true }

    func start() {
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in Task { await self?.cameForward() } }
            .store(in: &cancellables)
        // The publishers fire before the value is set.
        Publishers.Merge(SportFollowStore.shared.objectWillChange, ScoreGuard.shared.objectWillChange)
            .prepend(())
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.updateWidget() }
            .store(in: &cancellables)
    }

    // MARK: Lock Screen

    func canFollow(_ event: SportEvent) -> Bool {
        guard !event.isRace, event.home != nil, event.away != nil, event.competition?.hasLiveScores == true,
              ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
        return event.state == .live || (event.state == .scheduled && event.hasTime && event.start.timeIntervalSinceNow < Self.lead)
    }

    /// Puts a match up. Asked for by the viewer, it also asks iOS for time in the background.
    func follow(_ event: SportEvent, askedByViewer: Bool = true) async {
        guard canFollow(event), !followed.contains(event.id), let attributes = MatchActivityAttributes(event) else { return }
        await store?.saveCrests(of: event.sides.map(\.team))
        guard (try? MatchActivity.request(attributes: attributes, content: Self.content(MatchScore(event)))) != nil else { return }
        remember(event.id)
        watch()
        if askedByViewer { askForBackground(attributes) }
    }

    func unfollow(_ eventId: String) async {
        for activity in running where activity.attributes.eventId == eventId { await activity.end(nil, dismissalPolicy: .immediate) }
        refreshFollowed()
    }

    private func cameForward() async {
        refreshFollowed()
        if !running.isEmpty { watch() }
        guard wantsTeams, !ScoreGuard.shared.isOn else { return }
        let offered = Set(defaults.stringArray(forKey: Self.offeredKey) ?? [])
        for event in await liveMatchesOfTeams() where !offered.contains(event.id) { await follow(event, askedByViewer: false) }
    }

    private func liveMatchesOfTeams() async -> [SportEvent] {
        let follows = SportFollowStore.shared
        let today = Calendar.current.dateInterval(of: .day, for: Date())!
        // A club also plays in cups: look in all its sport's competitions.
        let sports = Set(follows.teams.compactMap { $0.competition?.sport })
        return await withTaskGroup(of: [SportEvent].self) { [directory] group in
            for competition in Competition.all where competition.hasLiveScores && sports.contains(competition.sport) {
                group.addTask { (try? await directory.events(in: competition, during: today)) ?? [] }
            }
            return await group.reduce(into: []) { $0 += $1 }
        }
        .filter { $0.state == .live && follows.hasFollowedTeam($0) }
    }

    /// One the viewer swiped away does not come back by itself.
    private func remember(_ eventId: String) {
        let offered = (defaults.stringArray(forKey: Self.offeredKey) ?? []) + [eventId]
        defaults.set(Array(offered.suffix(50)), forKey: Self.offeredKey)
        refreshFollowed()
    }

    private func refreshFollowed() {
        let ids = Set(running.map(\.attributes.eventId))
        if ids != followed { followed = ids }
    }

    // MARK: Scores

    private static func content(_ score: MatchScore) -> ActivityContent<MatchScore> {
        ActivityContent(state: score, staleDate: score.phase == .live ? Date(timeIntervalSinceNow: 180) : nil)
    }

    private func watch() {
        guard loop == nil else { return }
        loop = Task {
            while !Task.isCancelled, !running.isEmpty {
                await update()
                try? await Task.sleep(for: Self.pace)
            }
            loop = nil
            finishBackground(success: true)
        }
    }

    private func update() async {
        for activity in running {
            let match = activity.attributes
            guard let competition = Competition.with(id: match.competitionId) else { continue }
            let day = Calendar.current.dateInterval(of: .day, for: match.start)!
            // No answer: the score shown gets old and says so.
            guard let event = try? await directory.events(in: competition, during: day).first(where: { $0.id == match.eventId }) else { continue }
            let score = MatchScore(event)
            if score.phase == .finished {
                await activity.end(Self.content(score), dismissalPolicy: .after(Date(timeIntervalSinceNow: 1800)))
            } else {
                await activity.update(Self.content(score))
            }
            background?.updateTitle("\(match.home.name) \(score.line ?? "–") \(match.away.name)", subtitle: score.clock ?? match.competitionName)
        }
        refreshFollowed()
    }

    // MARK: Background

    private func askForBackground(_ match: MatchActivityAttributes) {
        guard background == nil, !isAskingForBackground, UIApplication.shared.applicationState == .active else { return }
        let identifier = "\(Self.taskPrefix).\(UUID().uuidString)"
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated { IOSLiveScores.shared.began(task) }
        }
        guard registered else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: "\(match.home.name) – \(match.away.name)",
                                                       subtitle: match.competitionName)
        request.strategy = .fail
        isAskingForBackground = (try? BGTaskScheduler.shared.submit(request)) != nil
    }

    private func began(_ task: BGTask) {
        isAskingForBackground = false
        guard let task = task as? BGContinuedProcessingTask, !running.isEmpty else { return task.setTaskCompleted(success: true) }
        background = task
        task.expirationHandler = { Task { @MainActor in IOSLiveScores.shared.finishBackground(success: false) } }
        // iOS ends a task that makes no progress: this one moves with the time spent following.
        task.progress.totalUnitCount = Int64(Self.lead + 3 * 3600)
        Task { [weak task] in
            while let task, self.background === task {
                task.progress.completedUnitCount += 5
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func finishBackground(success: Bool) {
        background?.setTaskCompleted(success: success)
        background = nil
    }

    // MARK: Widget

    private func updateWidget() {
        guard let store else { return }
        let scores = ScoreGuard.shared
        let state = TeamWidgetState(teams: SportFollowStore.shared.teams, hidesScores: scores.isOn, revealed: scores.revealedIds)
        guard state != store.read(), (try? store.write(state)) != nil else { return }
        WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
    }
}
