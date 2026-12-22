// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import Foundation

/// Plays on a Chromecast and drives it: the app's remote control, the Lock Screen and Control Center all go through here.
@MainActor
final class IOSCastController: ObservableObject {
    enum Phase: Equatable {
        case connecting, loading, playing, paused, buffering, ended
        case failed(String)
    }

    /// The device in use; nil when nothing is cast.
    @Published private(set) var device: CastDevice?
    @Published private(set) var phase = Phase.connecting
    @Published private(set) var volume: CastVolume?
    @Published private(set) var source: (any IOSCastSource)?
    @Published private(set) var next: (any IOSCastSource)?
    /// A skip or a drag on its way to the TV.
    @Published private var pendingSeek: TimeInterval?

    /// Casting ended: the viewer stopped it here or on the TV.
    var onStopped: (() -> Void)?

    private var client: CastClient?
    private var relay: CastRelay?
    private var media: CastMediaStatus?
    private var work: Task<Void, Never>?
    private var clock: Task<Void, Never>?
    private var nextLookup: Task<Void, Never>?
    /// The TV refused the server's own address once; the rest of this title comes through this device.
    private var usesRelay = false
    private let nowPlaying = IOSNowPlaying()
    private let silence = IOSSilentAudio()

    var isActive: Bool { device != nil }
    var isPlaying: Bool { phase == .playing || phase == .buffering }
    var isBusy: Bool { [.connecting, .loading, .buffering].contains(phase) }
    var duration: TimeInterval { media?.duration ?? source?.duration ?? 0 }

    /// Where the TV is, between its reports too.
    var position: TimeInterval {
        if let pendingSeek { return pendingSeek }
        return media?.position(at: Date()) ?? lastPosition
    }
    private var lastPosition: TimeInterval = 0

    // MARK: - Starting

    /// Connects to `device` and plays `source` there.
    func start(_ source: any IOSCastSource, on device: CastDevice) {
        stop()
        self.device = device
        silence.start()
        play(source)
    }

    /// Plays something else on the connected device.
    func play(_ source: any IOSCastSource) {
        guard isActive else { return }
        finishSource()
        self.source = source
        usesRelay = false
        lastPosition = 0
        source.onItemChange = { [weak self] in self?.showNowPlaying() }
        lookUpNext(after: source)
        load(at: nil)
        showNowPlaying()
    }

    private func load(at time: TimeInterval?) {
        guard let source, let device else { return }
        work?.cancel()
        if let time { lastPosition = time }
        media = nil
        client?.leaveMedia()
        pendingSeek = nil
        set(client == nil ? .connecting : .loading)
        work = Task {
            do {
                let client = try await connectedClient(to: device)
                try Task.checkCancellation()
                set(.loading)
                let stream = try await source.open(at: time)
                try Task.checkCancellation()
                let url = try await address(for: stream, client: client)
                try Task.checkCancellation()
                lastPosition = stream.startTime ?? lastPosition
                let item = source.nowPlayingItem
                try await client.load(CastMedia(
                    url: url, title: item.title, subtitle: item.subtitle, artworkURL: item.artworkURL,
                    isLive: item.isLive, startTime: stream.startTime, duration: source.duration))
                try Task.checkCancellation()
                source.didLoad()
                startClock()
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                if (error as? CastError) == .cannotPlay, retryThroughRelay() { return }
                fail(error)
            }
        }
    }

    private func connectedClient(to device: CastDevice) async throws -> CastClient {
        if let client { return client }
        let client = CastClient(device: device)
        try await client.start()
        guard self.device == device, !Task.isCancelled else {
            client.stop(closingPlayer: false)
            throw CancellationError()
        }
        client.onMedia = { [weak self] in self?.mediaChanged($0) }
        client.onVolume = { [weak self] in self?.volume = $0 }
        client.onEnded = { [weak self] in self?.connectionEnded($0) }
        volume = client.volume
        self.client = client
        return client
    }

    /// The server's own address, or this device's when the stream has to pass through it.
    private func address(for stream: IOSCastStream, client: CastClient) async throws -> URL {
        closeRelay()
        guard stream.needsRelay || usesRelay else { return stream.url }
        guard let local = client.localAddress else { throw CastError.unreachable }
        let relay = CastRelay(source: stream.url, headers: stream.headers)
        self.relay = relay
        return try await relay.start(address: local)
    }

    private func closeRelay() {
        guard let relay else { return }
        self.relay = nil
        Task { await relay.stop() }
    }

    /// A server may not allow the TV's player, or have a certificate only this app trusts.
    private func retryThroughRelay() -> Bool {
        guard !usesRelay, source?.nowPlayingItem.isLive == false else { return false }
        usesRelay = true
        load(at: lastPosition)
        return true
    }

    // MARK: - Controls

    func playPause() { isPlaying ? pause() : resume() }

    func pause() { client?.pause() }

    func resume() {
        if phase == .ended { load(at: 0) } else { client?.play() }
    }

    func retry() { load(at: lastPosition) }

    /// Taps in a row add up: each starts from where the one before will land.
    func skip(by seconds: Double) { seek(to: position + seconds) }

    func seek(to time: TimeInterval) {
        guard media != nil, source?.nowPlayingItem.isLive == false else { return }
        let time = min(max(0, time), duration > 0 ? max(0, duration - 1) : .infinity)
        pendingSeek = time
        client?.seek(to: time)
        updateNowPlaying()
    }

    func setVolume(_ level: Double) {
        volume?.level = level
        client?.setVolume(level)
    }

    func toggleMute() {
        guard let volume else { return }
        client?.setMuted(!volume.isMuted)
    }

    func selectAudio(_ id: Int) {
        source?.selectAudio(id)
        load(at: position)
    }

    func selectSubtitle(_ id: Int?) {
        source?.selectSubtitle(id)
        load(at: position)
    }

    func playNext() {
        if let next { play(next) }
    }

    /// Ends playback on the TV and leaves it.
    func stop() {
        guard isActive else { return }
        let client = client
        reset()
        client?.stop(closingPlayer: true)
        onStopped?()
    }

    private func reset() {
        work?.cancel()
        finishSource()
        client?.onEnded = nil
        client = nil
        silence.stop()
        nowPlaying.stop()
        source = nil
        next = nil
        volume = nil
        device = nil
        phase = .connecting
    }

    /// Final reports for the title that is leaving the TV.
    private func finishSource() {
        guard let source else { return }
        source.onItemChange = nil
        source.finish(at: position)
        lastPosition = 0
        clock?.cancel()
        nextLookup?.cancel()
        next = nil
        media = nil
        pendingSeek = nil
        closeRelay()
    }

    // MARK: - What the TV says

    private func mediaChanged(_ status: CastMediaStatus?) {
        guard let status else { return }
        if status.state == .idle, media == nil, status.idleReason != .error { return }
        media = status
        if status.time > 0 { lastPosition = status.time }
        switch status.state {
        case .playing:
            pendingSeek = nil
            set(.playing)
        case .paused:
            pendingSeek = nil
            set(.paused)
        case .buffering, .loading: set(.buffering)
        case .idle: idled(status.idleReason)
        }
    }

    private func idled(_ reason: CastMediaStatus.IdleReason?) {
        switch reason {
        case .finished: finished()
        case .error:
            if !retryThroughRelay() { fail(CastError.cannotPlay) }
        case .cancelled: stop()
        // Another title is replacing this one.
        case .interrupted, nil: break
        }
    }

    private func finished() {
        lastPosition = max(duration, lastPosition)
        media = nil
        source?.finish(at: lastPosition)
        if let next { return play(next) }
        clock?.cancel()
        set(.ended)
    }

    /// Wi-Fi drops while the TV plays on, so a lost connection is taken up again before giving up.
    private func connectionEnded(_ ending: CastClient.Ending) {
        client = nil
        guard ending == .lost, let device, media != nil else { return ending == .playerClosed ? stop() : fail(CastError.unreachable) }
        lastPosition = position
        set(.buffering)
        work?.cancel()
        work = Task {
            for delay in [0, 2, 5] {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                guard let client = try? await connectedClient(to: device) else { continue }
                try? await client.refreshMedia()
                if client.media == nil { load(at: lastPosition) }
                return
            }
            guard !Task.isCancelled else { return }
            fail(CastError.unreachable)
        }
    }

    private func fail(_ error: Error) {
        clock?.cancel()
        closeRelay()
        client?.pause()
        let message = (error as? CastError)?.errorDescription ?? (error as? ServerRefusal)?.message
        set(.failed(message ?? PlaybackFailure.message(for: error)))
    }

    private func set(_ new: Phase) {
        if phase != new { phase = new }
        switch new {
        case .playing: source?.transportChanged(.playing)
        case .paused: source?.transportChanged(.paused)
        case .buffering: source?.transportChanged(.buffering)
        case .connecting, .loading, .ended, .failed: source?.transportChanged(.other)
        }
        updateNowPlaying()
    }

    // MARK: - Around it

    private func startClock() {
        clock?.cancel()
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                if phase == .playing { source?.tick(position) }
            }
        }
    }

    private func lookUpNext(after source: any IOSCastSource) {
        nextLookup = Task {
            let found = await source.next
            guard !Task.isCancelled, self.source === source else { return }
            next = found
            nowPlaying.hasNext = found != nil
        }
    }

    private func showNowPlaying() {
        guard let item = source?.nowPlayingItem else { return }
        silence.play()
        let defaults = UserDefaults.standard
        nowPlaying.start(
            item,
            commands: IOSNowPlaying.Commands(
                play: { [weak self] in self?.resume() },
                pause: { [weak self] in self?.pause() },
                skip: { [weak self] in self?.skip(by: $0) },
                seek: item.isLive ? nil : { [weak self] in self?.seek(to: $0) },
                next: item.isLive ? nil : { [weak self] in self?.playNext() }
            ),
            skipBackward: Double(defaults.object(forKey: SkipLengthKeys.back) as? Int ?? 10),
            skipForward: Double(defaults.object(forKey: SkipLengthKeys.forward) as? Int ?? 30)
        )
        nowPlaying.hasNext = next != nil
        updateNowPlaying()
    }

    private func updateNowPlaying() {
        nowPlaying.update(elapsed: position, duration: duration, rate: phase == .playing ? 1 : 0)
    }
}
