// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import SwiftUI

/// A Live TV channel on the iOS player. Switches channel in place.
@MainActor
final class IOSLivePlayback: ObservableObject, IOSPlaybackSession {
    let player = AetherPlayer()
    @Published private(set) var channel: UnifiedChannel
    /// Shown instead of the engine's failure: a refused tune or a busy tuner.
    @Published private(set) var notice: String?
    /// Start from Beginning or Watch Live, for a recording in progress (#444).
    @Published private(set) var startQuestion: LiveStartQuestion?
    /// How far the session's edge trails live: nonzero only after a join at a
    /// recording's start, which then plays at 1x.
    @Published private(set) var liveLag: TimeInterval = 0
    /// The same station in every quality and folder, the current channel included.
    @Published private(set) var copies: [UnifiedChannel] = []
    /// Says that the app changed channel by itself, for a few seconds.
    @Published private(set) var switchNotice: String?
    /// The channel a swipe leads to, named on screen before and while it loads.
    @Published private(set) var surfedChannel: UnifiedChannel?
    /// The channels to pick from without leaving the picture, and which of them is on.
    @Published private(set) var strip: [Station] = []
    @Published private(set) var stripSelection: String?
    var onItemChange: (() -> Void)?
    /// In multiview the channel joins live without asking, and leaves alone the ones already shown.
    var isTile = false { didSet { player.isTile = isTile } }
    var takenChannels: () -> Set<String> = { [] }
    /// The next join is Go Live from such a session: no question, the edge.
    private var joinsLiveWithoutAsking = false
    /// The recording this session plays from (Start from Beginning), and where it was loaded.
    private var recordingStart: LiveRecordingStart?

    private let store = LiveTVDataStore.shared
    private let keepalive = PlexLiveTimelineKeepalive()
    private var loadTask: Task<Void, Never>?
    private var watchTask: Task<Void, Never>?
    private var rolloverTask: Task<Void, Never>?
    private var shownProgramId: String?
    private var failover = ChannelFailover()
    private var outageTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var surf: ChannelSurf
    private var surfTask: Task<Void, Never>?
    /// Swipes in a row load only the channel they end on: a provider often allows one stream at a time.
    private static let surfPause: Duration = .milliseconds(600)
    /// While a load runs it reports its own failure, after asking whether the source is busy.
    private var isJoining = false
    /// A provider can refuse a stream while it still counts the one just left, so a quick refusal is asked again once.
    private var mayAskAgain = true
    private static let quickRefusal: TimeInterval = 4

    /// Skips stack here and land as one seek once the taps settle: AVPlayer
    /// cancelling its segment loads for every superseded seek is what takes a
    /// live item down under rapid taps.
    private let windowSeeker = LiveWindowSeekController()

    /// `page` is the channels shown around this one, which swipes then go through.
    init(channel: UnifiedChannel, page: [UnifiedChannel] = []) {
        self.channel = channel
        surf = ChannelSurf(from: channel, on: page, in: store.channels)
        let player = player
        windowSeeker.attach(LiveWindowSeekController.Player(
            window: { [weak player] in
                guard let window = player?.liveWindow, let range = window.seekableRange else { return nil }
                return LiveSeekableWindow(lowerBound: range.lowerBound, upperBound: window.edgeTime)
            },
            position: { [weak player] in player?.liveWindow.playhead ?? 0 },
            seek: { [weak self] in await self?.seekWithinRecording(to: $0) },
            seekToLiveEdge: { [weak self] in await self?.seekToLiveEdge() },
            play: { [weak player] in player?.play() },
            isUserPaused: { [weak player] in player?.state == .paused },
            reach: { [weak self] in
                guard let self, let start = self.recordingStart else { return (0, 0) }
                return start.reach(lag: self.liveLag)
            }
        ))
        windowSeeker.onChange = { [weak self] in self?.objectWillChange.send() }
        readStrip()
    }

    /// Where stacked skips will land while they settle, on the session axis.
    var stagedSkipTarget: Double? {
        if case .position(let target) = windowSeeker.pendingRequest { return target }
        return nil
    }

    /// Skip within the rewind window, stacked; without one, the player's own skip.
    func skip(by seconds: Double) {
        if player.liveWindow.seekableRange != nil || windowSeeker.isLanding {
            windowSeeker.step(by: seconds)
        } else {
            Task { await player.skip(by: seconds) }
        }
    }

    /// A seek on the session axis. The engine fetches a recording's backlog at 1x, so a target
    /// past what it holds (or before where this join began) reloads the recording there.
    private func seekWithinRecording(to target: Double) async {
        let window = player.liveWindow
        if let start = recordingStart, liveLag > 0, let range = window.seekableRange,
           let offset = start.rejoinOffset(
               forSessionPosition: target,
               in: LiveSeekableWindow(lowerBound: range.lowerBound, upperBound: window.edgeTime),
               edgeWall: Date().addingTimeInterval(-liveLag)) {
            await reloadRecording(start.joining(atOffset: offset))
            return
        }
        await player.seekLive(to: target)
    }

    /// Loads the same recorder session from a later (or earlier) offset. The tune and its
    /// keepalive stay, so a skip costs one playlist fetch, not a re-tune.
    private func reloadRecording(_ start: LiveRecordingStart) async {
        recordingStart = start
        liveLag = start.lag(at: Date())
        await reloadEngine(start.url, joinsAtRecordingStart: true)
    }

    /// The same recorder session joined at its head, which is live: no re-tune.
    private func reloadAtLive(_ start: LiveRecordingStart) async {
        let head = start.joining(atOffset: Date().timeIntervalSince(start.firstSegmentAired) - LiveRecordingStart.headMargin)
        recordingStart = nil
        liveLag = 0
        await reloadEngine(head.url, joinsAtRecordingStart: false)
    }

    /// Reloads the engine on the session already tuned. Awaited, so the skip control holds
    /// presses until the new window exists.
    private func reloadEngine(_ url: URL, joinsAtRecordingStart: Bool) async {
        let headers = LiveTVClientIdentity.streamHeaders(for: channel)
        loadTask?.cancel()
        let task = Task {
            do {
                try await player.loadLive(url: url, headers: headers,
                                          forceEngineDemux: true, joinsAtRecordingStart: joinsAtRecordingStart)
            } catch {
                guard !Task.isCancelled, !isCancellationError(error) else { return }
                // The session is gone: join live again rather than ask a second time.
                joinsLiveWithoutAsking = true
                retry()
            }
        }
        loadTask = task
        await task.value
    }

    /// The controller's far end. Behind a recording's head, live is the recording's head.
    private func seekToLiveEdge() async {
        if liveLag > 0, let start = recordingStart {
            await reloadAtLive(start)
        } else {
            await player.seekToLiveEdge()
        }
    }

    func goLive() {
        if liveLag > 0, let start = recordingStart {
            windowSeeker.cancelPending()
            Task { await reloadAtLive(start) }
            return
        }
        if liveLag > 0 {
            // Joined at a recording's start, the session only reaches its own edge; live is a new join.
            joinsLiveWithoutAsking = true
            retry()
            return
        }
        windowSeeker.cancelPending()
        Task { await player.seekToLiveEdge() }
    }

    func seek(to sessionSeconds: Double) {
        windowSeeker.cancelPending()
        Task { await player.seekLive(to: sessionSeconds) }
    }

    var programme: UnifiedProgram? { store.getCurrentProgram(for: channel) }

    var nowPlayingItem: IOSNowPlaying.Item {
        let programme = programme
        return IOSNowPlaying.Item(
            title: programme?.displayTitle ?? channel.name,
            subtitle: programme == nil ? nil : channel.name,
            artworkURL: channel.logoURL,
            isLive: true
        )
    }

    func begin() async {
        startRollover()
        retry()
        await loadTask?.value
    }

    func end() {
        windowSeeker.reset()
        loadTask?.cancel()
        watchTask?.cancel()
        rolloverTask?.cancel()
        outageTask?.cancel()
        noticeTask?.cancel()
        surfTask?.cancel()
        keepalive.stop()
        SubscriptionLine.shared.release(self)
    }

    func screen(_ controller: IOSPlaybackController) -> AnyView {
        AnyView(IOSLivePlayerScreen(session: self, player: player, controller: controller))
    }

    var canCast: Bool { true }
    func castSource() -> (any IOSCastSource)? { IOSCastLiveSource(channel: channel) }

    /// A channel picked in a list. Another copy of this station leaves the viewer where they were among the channels.
    func switchChannel(to newChannel: UnifiedChannel) {
        surfTask?.cancel()
        surfedChannel = nil
        if !surf.move(to: newChannel), !copies.contains(where: { $0.id == newChannel.id }) {
            surf = ChannelSurf(from: newChannel, in: store.channels)
        }
        play(newChannel)
    }

    /// The next or previous channel. It is named at once and loads when the swipes stop.
    func changeChannel(forward: Bool) {
        guard let next = surf.step(forward: forward, passing: LiveTVDataStore.isLocked) else { return }
        surfedChannel = next
        surfTask?.cancel()
        surfTask = Task { [weak self] in
            try? await Task.sleep(for: Self.surfPause)
            guard !Task.isCancelled else { return }
            self?.play(next)
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.surfedChannel = nil }
        }
    }

    /// Lays out the strip around the channel on screen. Again once a folder is locked.
    func readStrip() {
        strip = surf.stations(passing: LiveTVDataStore.isLocked)
        stripSelection = strip.first { $0.copies.contains { $0.id == channel.id } }?.id
    }

    private func play(_ newChannel: UnifiedChannel) {
        guard newChannel.id != channel.id else { return }
        switchNotice = nil
        show(newChannel)
        retry()
    }

    private func show(_ newChannel: UnifiedChannel) {
        channel = newChannel
        readStrip()
        shownProgramId = programme?.id
        onItemChange?()
    }

    /// The viewer's own choice of channel, so every copy may be tried again.
    func retry() {
        failover.reset()
        join()
    }

    private func join() {
        loadTask?.cancel()
        mayAskAgain = true
        loadTask = Task { await load() }
        watchForOutage()
    }

    // MARK: - Switching copies

    func findCopies() async {
        let channel = channel
        let found = await ChannelVariants.search(for: channel, in: store.channels)
        if channel.id == self.channel.id { copies = found }
    }

    /// Follows the stream while it plays. A new join starts a new watch.
    private func watchForOutage() {
        outageTask?.cancel()
        outageTask = Task { [weak self] in
            guard var watch = self.map({ StreamWatch(copiesLeft: $0.failover.copiesLeft) }) else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                switch watch.sample(self.streamHealth, position: self.player.currentTime, at: ProcessInfo.processInfo.systemUptime) {
                case .steady: self.failover.reset()
                case .stopped: if await self.moveToCopy(after: .stopped) { return }
                case .tooSlow: if await self.moveToCopy(after: .tooSlow) { return }
                case nil: break
                }
            }
        }
    }

    private var streamHealth: StreamWatch.Health {
        if startQuestion != nil { return .paused }
        switch player.state {
        case .failed, .ended: return isJoining ? .waiting : .failed
        case .paused: return .paused
        case .playing: return player.isBuffering || player.isStalled ? .waiting : .playing
        case .idle, .loading: return notice == nil ? .waiting : .paused
        }
    }

    /// Plays another copy of the station. False when there is none, or the device is offline.
    private func moveToCopy(after cut: ChannelFailover.Cut) async -> Bool {
        guard ChannelFailover.isEnabled(), !NetworkPathMonitor.shared.isOffline else { return false }
        let stopped = channel
        if !copies.contains(where: { $0.id == stopped.id }) { await findCopies() }
        guard !Task.isCancelled, channel.id == stopped.id,
              let copy = failover.next(after: stopped, cut: cut, copies: copies, excluding: takenChannels()) else { return false }
        show(copy)
        announceSwitch(from: stopped, to: copy, cut: cut)
        join()
        return true
    }

    private func announceSwitch(from stopped: UnifiedChannel, to copy: UnifiedChannel, cut: ChannelFailover.Cut) {
        switchNotice = ChannelFailover.notice(from: stopped, to: copy, cut: cut)
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { self?.switchNotice = nil }
        }
    }

    private func load() async {
        isJoining = true
        defer { if !Task.isCancelled { isJoining = false } }
        notice = nil
        liveLag = 0
        recordingStart = nil
        windowSeeker.cancelPending()
        keepalive.stop()
        watchTask?.cancel()
        let channel = channel
        if !isTile, !(await store.mayStart(channel, ask: ask)) {
            if !Task.isCancelled { notice = LiveStartQuestion.declined }
            return
        }
        if channel.sourceType.followsServer {
            SubscriptionLine.shared.release(self)
        } else {
            await SubscriptionLine.shared.take(for: self)
            guard !Task.isCancelled else { return }
        }
        watchTask = store.beganWatching(channel)

        let url: URL
        let recordingStart: LiveRecordingStart?
        do {
            let resolved = try await store.resolveStreamURLAndRecordingStart(for: channel)
            guard let resolvedURL = resolved.url else {
                if await moveToCopy(after: .stopped) { return }
                notice = String(localized: "This channel has no stream.")
                return
            }
            url = resolvedURL
            recordingStart = resolved.recordingStart
        } catch {
            guard !Task.isCancelled, !isCancellationError(error) else { return }
            if await moveToCopy(after: .stopped) { return }
            notice = error is PlexLiveTuneError
                ? String(localized: "Couldn't tune this channel. All tuners may be busy.")
                : (error as? TvheadendError)?.errorDescription ?? String(localized: "Couldn't tune this channel.")
            return
        }
        // A tune that finished after Close or a switch still holds the tuner.
        guard !Task.isCancelled else { PlexLiveTimelineKeepalive.release(url); return }

        // A no-op unless the URL is a Plex tuned session.
        keepalive.start(url: url)
        let asksForStart = !joinsLiveWithoutAsking && !isTile
        joinsLiveWithoutAsking = false
        var fromStart: LiveRecordingStart?
        if asksForStart, let recordingStart {
            if await ask(LiveStartQuestion(recording: recordingStart.recording)) { fromStart = recordingStart }
            guard !Task.isCancelled else { return }
        }
        self.recordingStart = fromStart
        liveLag = fromStart?.lag(at: Date()) ?? 0
        let headers = LiveTVClientIdentity.streamHeaders(for: channel)
        let asked = ProcessInfo.processInfo.systemUptime
        do {
            try await player.loadLive(url: fromStart?.url ?? url, headers: headers,
                                      forceEngineDemux: url.path.hasPrefix("/livetv/sessions/"),
                                      joinsAtRecordingStart: fromStart != nil)
        } catch {
            guard !Task.isCancelled, !isCancellationError(error) else { return }
            keepalive.stop()
            let isBusy = channel.sourceType != .plex ? await LiveTunerBusy.sourceIsBusy(url, headers: headers) : false
            guard !Task.isCancelled else { return }
            if channel.sourceType != .plex, fromStart == nil, mayAskAgain,
               ProcessInfo.processInfo.systemUptime - asked < Self.quickRefusal {
                mayAskAgain = false
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { await load() }
                return
            }
            if await moveToCopy(after: isBusy ? .sourceBusy : .stopped) { return }
            if isBusy {
                notice = String(localized: "All tuners are busy. Stop another stream and try again.")
            }
        }
    }

    private func ask(_ question: LiveStartQuestion) async -> Bool {
        defer { if startQuestion === question { startQuestion = nil } }
        return await question.ask { startQuestion = question }
    }

    /// Now Playing follows the programme across its boundaries.
    private func startRollover() {
        shownProgramId = programme?.id
        rolloverTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let self else { return }
                let id = self.programme?.id
                if id != self.shownProgramId {
                    self.shownProgramId = id
                    self.onItemChange?()
                }
            }
        }
    }
}
