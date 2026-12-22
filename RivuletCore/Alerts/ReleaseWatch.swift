// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import Foundation

/// Watches the liked titles, and tells what is new since the last look.
@MainActor
final class ReleaseWatch: ObservableObject {
    static let shared = ReleaseWatch()
    nonisolated static let storageKey = "releaseWatch"
    /// Two public services answer; asking again sooner would tell nothing new.
    private static let interval: TimeInterval = 12 * 3600

    private nonisolated struct Saved: Codable {
        var known: [String: Release] = [:]
        var checkedTitles: Set<String> = []
        var checkedAt: Date?
    }

    /// Announced or coming, soonest first; undated ones last.
    @Published private(set) var coming: [Release] = []

    private var saved: Saved
    private let defaults: UserDefaults
    private let source: any ReleaseSource

    init(source: any ReleaseSource = PublicReleaseSource(), defaults: UserDefaults = .standard, now: Date = Date()) {
        self.source = source
        self.defaults = defaults
        saved = defaults.data(forKey: Self.storageKey).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
        coming = Self.coming(saved.known, now: now)
    }

    func isDue(now: Date = Date()) -> Bool { saved.checkedAt.map { now.timeIntervalSince($0) >= Self.interval } ?? true }

    /// Looks up `titles` and returns the news to tell at once: what a title liked before
    /// did not have last time, or a date it now has. A title just liked brings no news.
    func check(_ titles: [LikedTitle], now: Date = Date()) async -> [PlannedAlert] {
        var updated = Saved(known: [:], checkedTitles: [], checkedAt: now)
        var news: [PlannedAlert] = []
        for title in Set(titles).sorted(by: { $0.imdbId < $1.imdbId }) {
            if Task.isCancelled { return [] }
            guard let found = try? await source.releases(following: title) else {
                // No answer: keep what was known, and stay ready to notice a change.
                updated.known.merge(saved.known.filter { $0.key.hasPrefix(title.imdbId + "/") }) { $1 }
                if saved.checkedTitles.contains(title.imdbId) { updated.checkedTitles.insert(title.imdbId) }
                continue
            }
            for release in found {
                updated.known[release.id] = release
                if saved.checkedTitles.contains(title.imdbId), let alert = Self.news(release, before: saved.known[release.id], now: now) {
                    news.append(alert)
                }
            }
            updated.checkedTitles.insert(title.imdbId)
        }
        saved = updated
        defaults.set(try? JSONEncoder().encode(updated), forKey: Self.storageKey)
        coming = Self.coming(updated.known, now: now)
        return news
    }

    /// An alert on the day each dated release comes out, at noon.
    func releaseDayAlerts(now: Date = Date(), calendar: Calendar = .current) -> [PlannedAlert] {
        coming.compactMap { release in
            guard let day = release.date, let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day), noon > now else { return nil }
            return PlannedAlert(id: release.id + "/day", date: noon, title: release.title, body: String(localized: "Out today."))
        }
    }

    private static func news(_ release: Release, before: Release?, now: Date) -> PlannedAlert? {
        guard release.date.map({ $0 > now }) ?? true else { return nil }
        if let before, before.date == release.date || release.date == nil { return nil }
        let body = release.date.map { String(localized: "Coming on \($0.formatted(date: .long, time: .omitted)).") }
            ?? String(localized: "Announced. No date yet.")
        return PlannedAlert(id: release.id, date: now, title: release.title, body: body)
    }

    private static func coming(_ known: [String: Release], now: Date) -> [Release] {
        known.values.filter { $0.date.map { $0 > now } ?? true }
            .sorted { ($0.date ?? .distantFuture, $0.title) < ($1.date ?? .distantFuture, $1.title) }
    }
}
