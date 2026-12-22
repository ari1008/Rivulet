// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import Foundation

/// Hides results until the viewer has seen the match, or asks for the score.
@MainActor
final class ScoreGuard: ObservableObject {
    static let shared = ScoreGuard()
    nonisolated static let enabledKey = "hidesScores"
    nonisolated static let revealedKey = "revealedScores"
    /// Results older than this are no longer listed anywhere, so nothing needs to remember them.
    private static let memory: TimeInterval = 60 * 86_400

    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: ViewerKeys.current(Self.enabledKey, in: defaults)) } }
    /// The events whose result may show, with when that was allowed.
    @Published private var revealed: [String: Date]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        (isOn, revealed) = Self.load(defaults)
    }

    private static func load(_ defaults: UserDefaults) -> (Bool, [String: Date]) {
        (defaults.bool(forKey: ViewerKeys.current(enabledKey, in: defaults)),
         defaults.dictionary(forKey: ViewerKeys.current(revealedKey, in: defaults)) as? [String: Date] ?? [:])
    }

    /// Another person uses the app, or iCloud changed the choices under us.
    func reload() {
        let (isOn, revealed) = Self.load(defaults)
        // Only a change is written back.
        if isOn != self.isOn { self.isOn = isOn }
        if revealed != self.revealed { self.revealed = revealed }
    }

    /// The events whose result may show.
    var revealedIds: Set<String> { Set(revealed.keys) }

    /// Whether `event` has a result the viewer has not seen.
    func hides(_ event: SportEvent) -> Bool {
        isOn && (event.state == .live || event.state == .finished) && revealed[event.id] == nil
    }

    /// The event as it may be shown.
    func shown(_ event: SportEvent) -> SportEvent { hides(event) ? event.withoutResult : event }

    func reveal(_ eventId: String, now: Date = Date()) {
        revealed = revealed.filter { now.timeIntervalSince($0.value) < Self.memory }
        revealed[eventId] = now
        defaults.set(revealed, forKey: ViewerKeys.current(Self.revealedKey, in: defaults))
    }

    func hideAgain(_ eventId: String) {
        revealed[eventId] = nil
        defaults.set(revealed, forKey: ViewerKeys.current(Self.revealedKey, in: defaults))
    }
}
