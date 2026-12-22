// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// A film or an episode on a Chromecast: its server converts it to what every model reads, and hears where it is.
@MainActor
final class IOSCastLibrarySource: IOSCastSource {
    /// 1080p that an older Chromecast decodes and Wi-Fi carries.
    private static let bestStep = QualityStep.ladder[2]

    private(set) var request: PlexPlaybackRequest
    var onItemChange: (() -> Void)?

    private let backend: any PlayerBackend
    private let queue: PlayQueue<PlexMetadata>?
    private let quality: StreamingQuality
    private var picks: TrackPicks
    private var replaced: [PlexPlaybackRequest] = []
    private var position: TimeInterval
    private let reports = PlaybackReportQueue()
    private lazy var timeline = PlaybackTimeline(reports: reports, position: { [weak self] in self?.position ?? 0 }) { [weak self] state, time in
        guard let self else { return { nil } }
        let request = request, backend = backend
        return { await backend.reportProgress(for: request, time: time, state: state.rawValue) }
    }

    /// `picks` are the tracks playing here, as the server's stream ids; without them the saved choices decide.
    init(request: PlexPlaybackRequest, backend: any PlayerBackend, queue: PlayQueue<PlexMetadata>?,
         picks: TrackPicks? = nil, startTime: TimeInterval?) {
        self.request = request
        self.backend = backend
        self.queue = queue
        self.picks = picks ?? TrackIntentResolver.startingPlexSelection(streams: request.item.Media?.first?.Part?.first?.Stream ?? [])
        quality = request.quality
        position = startTime ?? 0
    }

    var nowPlayingItem: IOSNowPlaying.Item {
        IOSNowPlaying.Item(
            title: request.item.displayTitle,
            subtitle: request.item.subtitle,
            artworkURL: backend.artworkURL(for: request.item, kind: .poster, width: 600, height: 900),
            isLive: false
        )
    }

    var duration: TimeInterval { request.item.durationSeconds ?? 0 }

    // MARK: - Tracks

    var audioTracks: [AetherPlayer.Track] { request.plexTracks(streamType: 2) }
    var subtitleTracks: [AetherPlayer.Track] { request.plexTracks(streamType: 3) }
    var selectedAudioID: Int? { picks.audio ?? request.selectedPlexStreamID(streamType: 2) }
    var selectedSubtitleID: Int? { picks.subtitle.map(\.trackID) ?? request.selectedPlexStreamID(streamType: 3) }

    func selectAudio(_ id: Int) { picks.audio = id }
    func selectSubtitle(_ id: Int?) { picks.subtitle = SubtitlePick(id) }

    // MARK: - Stream

    func open(at time: TimeInterval?) async throws -> IOSCastStream {
        guard !request.isLocal else { throw CastError.noServerStream }
        let time = time ?? position
        let step = Self.step(for: request.plan)
        let next = try await backend.reloadedPlayback(
            of: request, quality: .step(step), plan: .transcode(step), at: time, streams: picks)
        await backend.selectStream(picks, in: next)
        if let refusal = await backend.openPlaySession(next), refusal.blocksTranscode {
            await backend.stopTranscode(next)
            throw refusal
        }
        replaced.append(request)
        request = next
        position = time
        timeline.begin()
        return IOSCastStream(
            url: CastStreamURL.make(next.url, headers: next.headers, token: next.token),
            headers: next.headers,
            startTime: next.startTime
        )
    }

    /// A lower step the viewer chose stays; anything above what the TV takes comes down to it.
    private static func step(for plan: StreamPlan) -> QualityStep {
        guard let step = plan.step, step.kbps < bestStep.kbps else { return bestStep }
        return step
    }

    func didLoad() {
        let old = replaced
        replaced = []
        Task { for request in old { await backend.stopTranscode(request) } }
    }

    // MARK: - Reports

    func transportChanged(_ transport: PlaybackTimeline.Transport) { timeline.transportChanged(transport) }

    func tick(_ time: TimeInterval) {
        position = time
        timeline.tick(time)
    }

    func finish(at time: TimeInterval) {
        guard timeline.stop(at: time) != nil else { return }
        let watched = (WatchProgressPolicy.progress(offsetSeconds: time, runtimeSeconds: duration) ?? 0)
            >= WatchProgressPolicy.completionThreshold
        let request = request, backend = backend
        reports.enqueue {
            if watched { await backend.markWatched(request) }
            await backend.stopTranscode(request)
            await backend.watchStateDidChange()
        }
    }

    // MARK: - Around it

    var next: (any IOSCastSource)? {
        get async {
            var queue = queue
            let item: PlexMetadata?
            if queue != nil {
                item = queue?.next
                queue?.advance()
            } else {
                item = await backend.nextEpisode(after: request.item, in: request)
            }
            guard let item, let next = try? await backend.upNextPlayback(for: item, quality: quality, previous: request) else { return nil }
            return IOSCastLibrarySource(request: next, backend: backend, queue: queue, startTime: next.startTime)
        }
    }

    func localSession(at time: TimeInterval) async throws -> any IOSPlaybackSession {
        let next = try await backend.reloadedPlayback(of: request, quality: quality, plan: nil, at: time, streams: picks)
        return IOSPlexPlayback(request: next, plex: backend, queue: queue)
    }
}
