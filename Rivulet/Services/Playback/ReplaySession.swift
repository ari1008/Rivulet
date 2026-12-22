// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import Foundation

/// Plays a programme from a channel's archive, on the programme's own clock. A provider serves an archive front
/// to back only, so a jump past what was read opens it again from there.
@MainActor
final class ReplaySession: ObservableObject {
    enum State: Equatable {
        case starting, playing, paused, ended
        case failed(String)
    }

    let replay: ChannelReplay
    let player = AetherPlayer()
    @Published private(set) var state = State.starting
    @Published private(set) var isBuffering = false
    /// Where the picture is, or where it will be once a jump lands.
    @Published private(set) var position: TimeInterval = 0

    /// A provider can take over ten seconds to send the first pictures, and the engine may wait forever.
    /// The second request finds the archive ready.
    private static let startLimit: Duration = .seconds(20)
    private static let secondStartLimit: Duration = .seconds(40)
    /// Jumps stop this short of the end, so the last seconds still play.
    private static let endMargin: TimeInterval = 5
    /// How much of a replay makes it seen: a match's programme goes on a while after the match.
    private static let seenShare = 0.85

    private let onSeen: (() -> Void)?
    private var isSeen = false
    private var wantsToPlay = true
    /// Where in the programme the open archive begins.
    private var openedAt: TimeInterval = 0
    /// Tells the current opening from the ones it replaced.
    private var opening = 0
    private var hasLoaded = false
    private var hasStarted = false
    private var seeks = SeekHoldLogic()
    private var startWatch: Task<Void, Never>?
    private var subscriptions: Set<AnyCancellable> = []

    init(_ replay: ChannelReplay, onSeen: (() -> Void)? = nil) {
        self.replay = replay
        self.onSeen = onSeen
        player.playbackStatePublisher.sink { [weak self] in self?.apply($0) }.store(in: &subscriptions)
        player.timePublisher.sink { [weak self] in self?.tick($0) }.store(in: &subscriptions)
        player.seekEvents.sink { [weak self] in self?.apply($0) }.store(in: &subscriptions)
        player.$isBuffering.sink { [weak self] in self?.isBuffering = $0 }.store(in: &subscriptions)
    }

    // MARK: Transport

    func start() { open(at: 0) }

    func play() {
        wantsToPlay = true
        if hasLoaded { player.play() } else if startWatch == nil { open(at: position) }
    }

    func pause() {
        wantsToPlay = false
        player.pause()
    }

    func seek(to time: TimeInterval) async {
        let target = min(max(0, time), max(0, replay.duration - Self.endMargin))
        let (left, current) = (position, opening)
        position = target
        if hasLoaded, target >= openedAt, await player.seekInArchive(to: target - openedAt) { return }
        guard current == opening else { return }
        if let offset = replay.reopening(forJumpTo: target, from: left) { open(at: offset) } else { position = left }
    }

    /// Lets go of the provider's connection and keeps the place, for `play()` to come back to.
    func stop() {
        opening += 1
        hasLoaded = false
        startWatch?.cancel()
        startWatch = nil
        player.stop()
    }

    // MARK: Opening

    private func open(at offset: TimeInterval, isSecondTry: Bool = false) {
        opening += 1
        let current = opening
        let (url, start) = replay.opened(at: offset)
        (openedAt, position, state) = (start, start, .starting)
        (hasLoaded, hasStarted, seeks) = (false, false, SeekHoldLogic())
        startWatch?.cancel()
        startWatch = Task { [weak self] in
            try? await Task.sleep(for: isSecondTry ? Self.secondStartLimit : Self.startLimit)
            guard let self, !Task.isCancelled, !hasStarted, wantsToPlay else { return }
            startFailed(isSecondTry: isSecondTry)
        }
        Task {
            do {
                try await player.loadArchive(url: url, headers: replay.channel.httpHeaders ?? [:],
                                             duration: replay.duration - start)
                guard current == opening else { return }
                hasLoaded = true
                if !wantsToPlay { player.pause() }
                apply(player.playbackState)
            } catch {
                if current == opening { startFailed(isSecondTry: isSecondTry) }
            }
        }
    }

    private func startFailed(isSecondTry: Bool) {
        guard isSecondTry else { return open(at: position, isSecondTry: true) }
        fail()
    }

    private func fail() {
        stop()
        state = .failed(String(localized: "The channel didn't send this program. Press Play to try again."))
    }

    // MARK: Player events

    private func apply(_ playback: UniversalPlaybackState) {
        // Until the load returns, the engine still tells of the opening before it.
        guard hasLoaded else { return }
        switch playback {
        case .playing: state = .playing
        case .paused: state = .paused
        case .ended: state = .ended
        case .failed: fail()
        case .idle, .loading, .ready, .buffering: break
        }
    }

    private func apply(_ event: SeekHoldEvent) {
        guard hasLoaded, let time = seeks.apply(event) else { return }
        position = openedAt + time
    }

    private func tick(_ time: TimeInterval) {
        guard hasLoaded, !seeks.isHolding, time > 0 else { return }
        hasStarted = true
        position = openedAt + time
        if !isSeen, position >= replay.duration * Self.seenShare {
            isSeen = true
            onSeen?()
        }
    }
}
