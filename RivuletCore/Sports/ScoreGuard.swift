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

    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: Self.enabledKey) } }
    /// The events whose result may show, with when that was allowed.
    @Published private var revealed: [String: Date]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isOn = defaults.bool(forKey: Self.enabledKey)
        revealed = defaults.dictionary(forKey: Self.revealedKey) as? [String: Date] ?? [:]
    }

    /// Whether `event` has a result the viewer has not seen.
    func hides(_ event: SportEvent) -> Bool {
        isOn && (event.state == .live || event.state == .finished) && revealed[event.id] == nil
    }

    /// The event as it may be shown.
    func shown(_ event: SportEvent) -> SportEvent { hides(event) ? event.withoutResult : event }

    func reveal(_ eventId: String, now: Date = Date()) {
        revealed = revealed.filter { now.timeIntervalSince($0.value) < Self.memory }
        revealed[eventId] = now
        defaults.set(revealed, forKey: Self.revealedKey)
    }

    func hideAgain(_ eventId: String) {
        revealed[eventId] = nil
        defaults.set(revealed, forKey: Self.revealedKey)
    }
}

extension SportEvent {
    /// Who plays, when and where, and nothing of how it went. The clock goes too: extra time tells of a draw.
    nonisolated var withoutResult: SportEvent {
        let sides = isRace ? [] : sides.map { Side(team: $0.team) }
        return SportEvent(id: id, competitionId: competitionId, title: title, stage: stage, start: start, hasTime: hasTime,
                          state: state, clock: nil, sides: sides, isRace: isRace)
    }
}
