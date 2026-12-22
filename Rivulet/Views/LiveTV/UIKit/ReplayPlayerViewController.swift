// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import AetherEngine
import Combine
import UIKit

/// A programme from a channel's archive, full screen. The remote works as on a film: Select or Play/Pause, Left and
/// Right to skip or scrub, Back to put the controls away and then leave.
final class ReplayPlayerViewController: UIViewController {
    private static let controlsTime: TimeInterval = 5

    private let session: ReplaySession
    private let inputCoordinator = PlaybackInputCoordinator()
    private lazy var remoteInput = PlayerRemoteInput(coordinator: inputCoordinator)
    private let scrub = PlayerScrubSession()

    private let picture = AetherPlayerView()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let message = UILabel()
    private let controls = UIView()
    private let progressBar = PlayerProgressBarView()

    private(set) var controlsVisible = false
    private var hideTimer: Timer?
    private var subscriptions: Set<AnyCancellable> = []
    /// The replay was running when the app went to the background, so it goes on by itself.
    private var resumesOnReturn = false

    static func present(_ replay: ChannelReplay, from host: UIViewController, onSeen: (() -> Void)? = nil) {
        host.present(ReplayPlayerViewController(replay, onSeen: onSeen), animated: true)
    }

    private init(_ replay: ChannelReplay, onSeen: (() -> Void)?) {
        session = ReplaySession(replay, onSeen: onSeen)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // A dismissal `viewDidDisappear` misses must not leave Music stood down.
    deinit {
        let player = ObjectIdentifier(self)
        Task { @MainActor in MusicQueue.shared.liveTVSessionEnded(player) }
    }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        picture.frame = view.bounds
        picture.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(picture)
        session.player.bind(view: picture)
        remoteInput.host = self
        remoteInput.install(in: view, above: picture)
        addControls()
        addStatus()

        inputCoordinator.target = self
        NowPlayingService.shared.attachLive(inputCoordinator: inputCoordinator)
        MusicQueue.shared.liveTVSessionBegan(ObjectIdentifier(self))
        UIApplication.shared.isIdleTimerDisabled = true
        observe()
        session.start()
        showControls()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        remoteInput.start()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        remoteInput.stop()
        guard isBeingDismissed || isMovingFromParent else { return }
        subscriptions = []
        hideTimer?.invalidate()
        scrub.cancel()
        session.stop()
        session.player.unbind(view: picture)
        NowPlayingService.shared.detachLive(inputCoordinator: inputCoordinator)
        MusicQueue.shared.liveTVSessionEnded(ObjectIdentifier(self))
        inputCoordinator.invalidate()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    // MARK: Views

    private func addControls() {
        let scrim = ChromeScrimView()
        scrim.frame = view.bounds
        scrim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controls.frame = view.bounds
        controls.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controls.isUserInteractionEnabled = false
        controls.alpha = 0
        controls.addSubview(scrim)
        view.addSubview(controls)

        let (eyebrow, title) = PlayerRailView.makeTitleLabels()
        eyebrow.text = ChannelName.title(of: session.replay.channel.name)
        title.text = session.replay.title
        for part in [eyebrow, title, progressBar] {
            part.translatesAutoresizingMaskIntoConstraints = false
            controls.addSubview(part)
        }
        let barTop = PlayerRailView.barTop - PlayerRailView.railHeight
        NSLayoutConstraint.activate([
            progressBar.leadingAnchor.constraint(equalTo: controls.leadingAnchor, constant: PlayerRailView.sideInset),
            progressBar.trailingAnchor.constraint(equalTo: controls.trailingAnchor, constant: -PlayerRailView.sideInset),
            progressBar.topAnchor.constraint(equalTo: controls.bottomAnchor, constant: barTop),
            title.leadingAnchor.constraint(equalTo: progressBar.leadingAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: progressBar.trailingAnchor),
            title.bottomAnchor.constraint(equalTo: progressBar.topAnchor, constant: -24),
            eyebrow.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            eyebrow.trailingAnchor.constraint(lessThanOrEqualTo: progressBar.trailingAnchor),
            eyebrow.bottomAnchor.constraint(equalTo: title.topAnchor, constant: -4),
        ])
    }

    private func addStatus() {
        spinner.color = .white
        message.font = .systemFont(ofSize: 32, weight: .medium)
        message.textColor = .white
        message.textAlignment = .center
        message.numberOfLines = 0
        for part in [spinner, message] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
            part.centerXAnchor.constraint(equalTo: view.centerXAnchor).isActive = true
            part.centerYAnchor.constraint(equalTo: view.centerYAnchor).isActive = true
        }
        message.widthAnchor.constraint(lessThanOrEqualToConstant: 1100).isActive = true
    }

    private func observe() {
        scrub.range = { [session] in 0...session.replay.duration }
        scrub.position = { [session] in session.position }
        scrub.holdsWheel = { RemoteInputHandler.isRingJogging }
        scrub.onBegan = { [weak self] in self?.showControls() }
        // A published value is read after it has changed.
        Publishers.Merge(session.objectWillChange, scrub.objectWillChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateControls() }
            .store(in: &subscriptions)
        session.$state.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.stateChanged(to: $0) }
            .store(in: &subscriptions)
        let center = NotificationCenter.default
        center.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.leftApp() }
            .store(in: &subscriptions)
        center.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.returnedToApp() }
            .store(in: &subscriptions)
    }

    // MARK: State

    private func stateChanged(to state: ReplaySession.State) {
        if state == .ended { return leave() }
        if case .failed(let text) = state { message.text = text } else { message.text = nil }
        // A pause keeps the controls up; anything else lets them go.
        showControls()
        updateControls()
        NowPlayingService.shared.updateLive(
            title: session.replay.title, channelName: session.replay.channel.name, isPlaying: state == .playing,
            artworkURL: session.replay.channel.logoURL, onScreenAt: Date())
    }

    private func updateControls() {
        let isWaiting = session.state == .starting || (session.isBuffering && session.state == .playing)
        if isWaiting { spinner.startAnimating() } else { spinner.stopAnimating() }
        progressBar.update(
            currentTime: session.position, duration: session.replay.duration, isScrubbing: scrub.isScrubbing,
            scrubTime: scrub.scrubTime, scanLevel: scrub.scrubSpeed, scrubThumbnail: nil, markers: [], chapters: [],
            isWheelScrubbing: scrub.wheelScrubbing)
    }

    /// The engine drops the picture in the background, so the replay lets go of the channel and keeps its place.
    private func leftApp() {
        resumesOnReturn = session.state == .playing || session.state == .starting
        scrub.cancel()
        session.pause()
        session.stop()
    }

    private func returnedToApp() {
        guard resumesOnReturn else { return }
        resumesOnReturn = false
        session.play()
    }

    // MARK: Controls

    private func showControls() {
        setControls(visible: true)
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: Self.controlsTime, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.session.state == .playing, !self.scrub.isScrubbing else { return }
                self.setControls(visible: false)
            }
        }
    }

    private func setControls(visible: Bool) {
        guard visible != controlsVisible else { return }
        controlsVisible = visible
        UIView.animate(withDuration: 0.25) { self.controls.alpha = visible ? 1 : 0 }
    }

    private func leave() { dismiss(animated: true) }

    // MARK: Remote

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [remoteInput.contentAnchor] }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !remoteInput.pressesBegan(presses) { super.pressesBegan(presses, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !remoteInput.pressesEnded(presses) { super.pressesEnded(presses, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !remoteInput.pressesCancelled(presses) { super.pressesCancelled(presses, with: event) }
    }

    override func pressesChanged(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !remoteInput.pressesChanged(presses) { super.pressesChanged(presses, with: event) }
    }

    /// The system sends its own dismiss after a Menu press that already closed something.
    override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        if presentedViewController == nil, remoteInput.consumesDismissEcho() {
            completion?()
            return
        }
        super.dismiss(animated: flag, completion: completion)
    }
}

// MARK: - PlaybackInputTarget

extension ReplayPlayerViewController: PlaybackInputTarget {
    var isScrubbingForInput: Bool { scrub.isScrubbing }

    func handleInputAction(_ action: PlaybackInputAction, source: PlaybackInputSource) {
        switch action {
        case .play: scrub.isScrubbing ? commitScrub() : session.play()
        case .pause: scrub.isScrubbing ? commitScrub() : session.pause()
        case .playPause:
            if scrub.isScrubbing {
                commitScrub()
            } else {
                isPaused || playbackFailed ? session.play() : session.pause()
            }
        case .seekRelative(let seconds):
            if scrub.isScrubbing, scrub.scrubSpeed != 0 {
                scrubInDirection(forward: seconds > 0)
            } else if scrub.isScrubbing {
                scrub.swipe(by: seconds)
            } else {
                seek(to: session.position + seconds)
            }
        case .scrubNudge(let forward): scrubInDirection(forward: forward)
        case .scrubRelative(let seconds):
            source == .siriMicroGamepad ? scrub.wheel(by: seconds) : scrub.swipe(by: seconds)
        case .scrubCommit: commitScrub()
        case .scrubCancel: cancelScrub()
        case .showInfo: showControls()
        case .back:
            if scrub.isScrubbing { cancelScrub() } else if !peelChromeLayer() { leave() }
        case .seekAbsolute, .stepSeek, .jumpSeek:
            // Steps arrive as `seekRelative`, and Control Center knows no length to seek in.
            break
        }
    }

    private func seek(to time: TimeInterval) {
        guard !playbackFailed else { return }
        showControls()
        Task { await session.seek(to: time) }
    }

    private func commitScrub() {
        guard let target = scrub.commit() else { return }
        RemoteInputHandler.active?.reset()
        session.play()
        seek(to: target)
    }
}

// MARK: - PlayerRemoteInputHost

extension ReplayPlayerViewController: PlayerRemoteInputHost {
    var isScrubbing: Bool { scrub.isScrubbing }
    var scrubSpeed: Int { scrub.scrubSpeed }
    var scrubSpan: TimeInterval { session.replay.duration }
    var isPaused: Bool { session.state == .paused }
    var playbackFailed: Bool { if case .failed = session.state { true } else { false } }
    var backClosesChrome: Bool { scrub.isScrubbing || controlsVisible }

    // The picture keeps focus: there is no button to move to.
    var controlsFocusActive: Bool { false }
    var controlsOwnFocus: Bool { false }
    var scrubberFocused: Bool { false }
    var scrubberOwnsFocus: Bool { false }
    var panelOwnsPresses: Bool { false }
    var postVideoUp: Bool { false }
    var descriptionUp: Bool { false }

    func showControlsTemporarily() { showControls() }
    func focusControls(on landing: PlayerControlsLanding) { showControls() }
    func hideControls() { setControls(visible: false) }
    func toggleClockTimes() {}
    func toggleFill() { session.player.fillsScreen.toggle() }
    func closeDescription() {}
    func exitPlayer() { leave() }
    func closeOpenPanel(for source: PlayerBackSource) -> Bool { false }

    func scrubInDirection(forward: Bool) {
        if !scrub.shuttle(forward: forward) { cancelScrub() }
    }

    func cancelScrub() {
        scrub.cancel()
        RemoteInputHandler.active?.reset()
        showControls()
    }

    func peelChromeLayer() -> Bool {
        guard controlsVisible else { return false }
        setControls(visible: false)
        return true
    }
}
