// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import Foundation

/// What the page of one match or race shows, kept up to date while it is open.
@MainActor
final class SportEventPage: ObservableObject {
    /// As the source tells it, result included.
    @Published private(set) var event: SportEvent
    @Published private(set) var recap = EventRecap()
    /// Until the first answer about what happened.
    @Published private(set) var isLoadingRecap: Bool
    /// Nil until the guide has been searched.
    @Published private(set) var broadcasts: [Broadcast]?
    @Published private(set) var replays: [ChannelReplay] = []

    private static let refreshInterval: Duration = .seconds(30)
    /// A match starts moving a little before its hour.
    private static let warmUp: TimeInterval = 1800
    private let feed: any SportsFeed

    init(event: SportEvent, feed: any SportsFeed = SportsDirectory()) {
        self.event = event
        self.feed = feed
        isLoadingRecap = event.state != .scheduled
    }

    /// Loads the recap, and keeps a live event moving.
    func follow() async {
        guard let competition = event.competition else { return isLoadingRecap = false }
        while !Task.isCancelled {
            if event.state != .scheduled, let found = try? await feed.recap(of: event, in: competition) { recap = found }
            isLoadingRecap = false
            guard event.state == .live || (event.state == .scheduled && event.start < Date().addingTimeInterval(Self.warmUp)) else { return }
            try? await Task.sleep(for: Self.refreshInterval)
            let day = Calendar.current.dateInterval(of: .day, for: event.start)!
            if let fresh = try? await feed.events(in: competition, during: day).first(where: { $0.id == event.id }) { event = fresh }
        }
    }

    func findChannels() async {
        let shown = await BroadcastGuide.shared.broadcasts(of: [event])[event.id] ?? []
        broadcasts = shown.worthWatching(at: Date())
        replays = await EventReplays.find(for: event, broadcasts: shown)
    }
}
