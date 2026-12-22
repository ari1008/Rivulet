// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import Foundation

/// The teams and competitions the viewer follows. One plain value under one key,
/// so it can join iCloud sync like the channel lists.
@MainActor
final class SportFollowStore: ObservableObject {
    static let shared = SportFollowStore()
    nonisolated static let storageKey = "sportFollows"

    nonisolated struct Saved: SyncMergeable {
        var teams: [SportTeam] = []
        var competitions: [String] = []

        func joined(with other: Self) -> Self {
            Saved(teams: SyncMerge.union(teams, other.teams), competitions: SyncMerge.union(competitions, other.competitions))
        }
    }

    @Published private var saved: Saved {
        didSet {
            // Reading someone's settings must not send them to iCloud as a change.
            guard let data = SyncMerge.encode(saved), data != SyncMerge.encode(Self.load(defaults)) else { return }
            defaults.set(data, forKey: ViewerKeys.current(Self.storageKey, in: defaults))
        }
    }

    var teams: [SportTeam] { saved.teams }
    var competitions: [Competition] { saved.competitions.compactMap(Competition.with(id:)) }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        saved = Self.load(defaults)
    }

    private static func load(_ defaults: UserDefaults) -> Saved {
        SyncMerge.decode(Saved.self, defaults.data(forKey: ViewerKeys.current(storageKey, in: defaults))) ?? Saved()
    }

    /// Another person uses the app, or iCloud changed the follows under us.
    func reload() { saved = Self.load(defaults) }

    func follows(_ team: SportTeam) -> Bool { saved.teams.contains(team) }
    func follows(_ competition: Competition) -> Bool { saved.competitions.contains(competition.id) }

    func toggle(_ team: SportTeam) {
        if let index = saved.teams.firstIndex(of: team) { saved.teams.remove(at: index) } else { saved.teams.append(team) }
    }

    func toggle(_ competition: Competition) {
        if let index = saved.competitions.firstIndex(of: competition.id) { saved.competitions.remove(at: index) }
        else { saved.competitions.append(competition.id) }
    }

    /// Whether the event has a followed team or belongs to a followed competition.
    func cares(about event: SportEvent) -> Bool { hasFollowedTeam(event) || saved.competitions.contains(event.competitionId) }

    func hasFollowedTeam(_ event: SportEvent) -> Bool { !event.isRace && event.sides.contains { saved.teams.contains($0.team) } }
}
