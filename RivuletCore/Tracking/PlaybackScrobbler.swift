// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Turns a player's reports into one tracking event per thing the person did. The services ask for exactly that:
/// a report every ten seconds would get the app blocked.
@MainActor
final class PlaybackScrobbler {
    private let hub: TrackingHub
    private var item: (key: String, title: Task<TrackedTitle?, Never>)?
    private var last: PlaybackTimeline.State?
    /// Events leave in the order they happened, though the first waits for the show's ids.
    private var tail: Task<Void, Never>?

    init(hub: TrackingHub? = nil) { self.hub = hub ?? .shared }

    /// The player reached `state` at `time` of `duration` seconds. `playback` is set for a Jellyfin or Emby item.
    func report(_ state: PlaybackTimeline.State, _ metadata: PlexMetadata, playback: ProviderPlayback?,
                at time: TimeInterval, of duration: TimeInterval) {
        guard duration > 0, time.isFinite, let title = TrackedTitle(metadata) else { return }
        let key = "\(playback?.item.ref.providerID ?? "")|\(metadata.ratingKey ?? title.key)"
        if item?.key != key {
            item = (key, Task { await Self.identified(title, playback) })
            last = nil
        }
        // Waiting for data is not something the person did, and nothing pauses or stops before it starts.
        guard let item, state != .buffering, state != last, state == .playing || last != nil else { return }
        last = state
        let progress = min(max(time / duration * 100, 0), 100)
        let event: TrackingEvent = switch state {
        case .playing: .started(progress)
        case .paused: .paused(progress)
        case .stopped, .buffering: .stopped(progress)
        }
        if state == .stopped {
            self.item = nil
            last = nil
        }
        let previous = tail
        tail = Task { [hub] in
            await previous?.value
            guard let title = await item.title.value else { return }
            hub.send(event, title)
            if case .stopped(let progress) = event, progress >= 80 { hub.noteWatched(title) }
        }
    }

    /// Asks for stars after a movie, or a show's last episode.
    func finished(_ metadata: PlexMetadata, playback: ProviderPlayback?, hasNext: Bool) {
        guard hub.asksForRating, !hasNext, let title = TrackedTitle(metadata) else { return }
        Task { [hub] in
            if let title = await Self.identified(title, playback) { hub.finished(title) }
        }
    }

    /// Returns once every report so far has reached the hub.
    func flush() async { await tail?.value }

    /// A Jellyfin or Emby episode carries its own ids only; the show's come from its page.
    private static func identified(_ title: TrackedTitle, _ playback: ProviderPlayback?) async -> TrackedTitle? {
        guard title.episode != nil, title.ids.isEmpty, let playback, let show = playback.item.grandparentRef,
              let detail = try? await playback.provider.fullDetail(for: show), var found = TrackedTitle(detail) else { return title }
        found.episode = title.episode
        return found
    }
}
