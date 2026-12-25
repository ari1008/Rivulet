// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import AVKit
import Combine
import SwiftUI
import UIKit

/// One playing item: what the full-screen player shows and what the system
/// controls drive. Plex VOD and Live TV each provide one.
@MainActor
protocol IOSPlaybackSession: AnyObject {
    var player: AetherPlayer { get }
    var nowPlayingItem: IOSNowPlaying.Item { get }
    /// Set by the controller; call it when `nowPlayingItem` changes (next episode, channel switch).
    var onItemChange: (() -> Void)? { get set }
    func begin() async
    /// Final reporting. The controller stops the player afterwards.
    func end()
    func screen(_ controller: IOSPlaybackController) -> AnyView
    /// The same thing for a Chromecast, from where it plays now. Nil when only this device can play it.
    func castSource() -> (any IOSCastSource)?
    var canCast: Bool { get }
}

extension IOSPlaybackSession {
    func castSource() -> (any IOSCastSource)? { nil }
    var canCast: Bool { false }
}

/// App-level owner of the active player, Picture in Picture and Now Playing,
/// so PiP outlives the full-screen view. Starting PiP dismisses the player,
/// PiP's restore button re-presents it, and closing PiP ends playback.
@MainActor
final class IOSPlaybackController: NSObject, ObservableObject {
    /// One for the app: the phone's screens and the CarPlay scene start the same player.
    static let shared = IOSPlaybackController()

    @Published var isPresented = false
    @Published private(set) var session: (any IOSPlaybackSession)?
    /// Several live channels at once, in place of `session`.
    @Published private(set) var multiview: IOSMultiview?
    @Published private(set) var isPictureInPicturePossible = false
    @Published private(set) var isPictureInPictureActive = false
    /// The player is closed while a TV plays on; `IOSPlaybackMiniBar` stands in for it.
    @Published private(set) var isMinimized = false
    /// True while a play is preparing; a second press in that window is ignored.
    @Published private(set) var isPreparing = false
    /// Why the last play failed, for the host's alert.
    @Published var playbackError: String?

    /// Plays in place of `session` while a Chromecast is connected.
    let cast = IOSCastController()

    /// Needed by Plex sessions; set at launch, because CarPlay can start the app with no window.
    weak var plex: PlexSession?

    /// The engine surface, kept here so it survives the view while PiP runs.
    private(set) var surface: UIView?
    private var pip: AVPictureInPictureController?
    private var pipUsesSampleBuffer = false
    private var pipPossibleObservation: AnyCancellable?
    private var isRestoring = false
    private let history = PlaybackHistoryRecorder()
    private let nowPlaying = IOSNowPlaying()
    private var cancellables = Set<AnyCancellable>()

    private override init() {
        super.init()
        cast.onStopped = { [weak self] in
            self?.isMinimized = false
            self?.isPresented = false
        }
    }

    // MARK: - Caller API

    /// Plays a Plex item full screen; a playlist's `queue` replaces Up Next.
    func play(_ request: PlexPlaybackRequest, queue: PlayQueue<PlexMetadata>? = nil) {
        guard let plex else { return }
        start(IOSPlexPlayback(request: request, plex: plex, queue: queue))
    }

    func setPreparing(_ preparing: Bool) { isPreparing = preparing }

    func start(_ newSession: any IOSPlaybackSession) {
        end()
        if cast.isActive {
            if let source = newSession.castSource() {
                cast.play(source)
                isMinimized = false
                isPresented = true
                return
            }
            cast.stop()
        }
        // Music yields to a film and does not start over one (`MusicQueue.videoOwnsNowPlaying`).
        NotificationCenter.default.post(name: .plexPlaybackStarted, object: nil)
        let surface = AetherPlayer.makeRenderSurface()
        newSession.player.bind(surface: surface)
        attach(newSession, surface: surface)
        Task { await newSession.begin() }
    }

    /// Puts a session on the full-screen player and the system controls. It may be playing already.
    private func attach(_ newSession: any IOSPlaybackSession, surface: UIView) {
        session = newSession
        self.surface = surface
        history.begin(kind: Self.historyKind(newSession))
        // A Live session's item changes with each programme; only Plex's next item is a new play.
        let itemIsPlay = newSession is IOSPlexPlayback
        newSession.onItemChange = { [weak self] in
            if itemIsPlay { self?.history.begin(kind: "vod") }
            self?.startNowPlaying()
        }
        observe(newSession.player)
        (newSession as? IOSPlexPlayback)?.$nextEpisode
            .sink { [weak self] in self?.nowPlaying.hasNext = $0 != nil }
            .store(in: &cancellables)
        startNowPlaying()
        isPresented = true
    }

    // MARK: - Multiview

    /// Shows several live channels at once, from the one now playing when there is one.
    func openMultiview() { openMultiview(adding: nil) }

    func openMultiview(adding channel: UnifiedChannel?) {
        var running: IOSMultiview.Tile?
        if let live = session as? IOSLivePlayback, let surface {
            detach()
            running = IOSMultiview.Tile(session: live, surface: surface)
        } else {
            end()
            cast.stop()
            NotificationCenter.default.post(name: .plexPlaybackStarted, object: nil)
        }
        multiview = IOSMultiview(adopting: running, adding: channel)
        UIApplication.shared.isIdleTimerDisabled = true
        isPresented = true
    }

    /// Gives one tile the whole screen, its stream still running, and closes the others.
    func watchFullScreen(_ tileId: UUID) {
        guard let multiview, let tile = multiview.take(tileId) else { return }
        multiview.end()
        tile.session.player.setMuted(false)
        attach(tile.session, surface: tile.surface)
        self.multiview = nil
    }

    /// Something plays here, in Picture in Picture or on a TV.
    var isPlayingSomewhere: Bool { session != nil || multiview != nil || cast.isActive }

    /// Close button: ends playback and leaves the screen.
    func close() {
        end()
        cast.stop()
        isPresented = false
    }

    // MARK: - Chromecast

    /// Moves what plays here to `device`.
    func castCurrent(to device: CastDevice) {
        guard let source = session?.castSource() else { return }
        end()
        // Music yields to a film on the TV as it does to one here.
        NotificationCenter.default.post(name: .plexPlaybackStarted, object: nil)
        cast.start(source, on: device)
    }

    /// Brings what the TV plays back to this device.
    func continueHere() {
        guard let source = cast.source else { return }
        setPreparing(true)
        Task {
            defer { setPreparing(false) }
            do {
                let session = try await source.localSession(at: cast.position)
                // The viewer may have closed it or gone to another title meanwhile.
                guard cast.source === source else { return }
                // The TV stops only now, so the player goes from one to the other without closing.
                cast.stop()
                start(session)
            } catch {
                close()
                playbackError = PlaybackFailure.message(for: error)
            }
        }
    }

    // MARK: - Leaving and coming back

    /// Swipe down: keep playing on the TV or in PiP when possible, otherwise close.
    func dismissGesture() {
        if cast.isActive || session?.player.screen.isElsewhere == true {
            isMinimized = true
            isPresented = false
        } else if session?.player.state == .playing, isPictureInPicturePossible {
            startPictureInPicture()
        } else {
            close()
        }
    }

    /// Brings the player back over the app after `dismissGesture` left a TV playing.
    func reopen() {
        guard session != nil || cast.isActive else { return }
        isMinimized = false
        isPresented = true
    }

    /// The picture came back from the TV. Nobody sees it with the player closed, so it waits.
    private func screenChanged(to screen: PlaybackScreen) {
        if isMinimized, !screen.isElsewhere { session?.player.pause() }
    }

    func startPictureInPicture() {
        pip?.startPictureInPicture()
    }

    /// Ends the session: final reports, player stop, PiP and Now Playing torn down.
    func end() {
        guard session != nil || multiview != nil else { return }
        NotificationCenter.default.post(name: .plexPlaybackStopped, object: nil)
        multiview?.end()
        multiview = nil
        let ended = session, surface = surface
        detach()
        ended?.end()
        if let surface { ended?.player.unbind(surface: surface) }
        ended?.player.stop()
    }

    /// Lets the session go without stopping it: the system controls and PiP leave it.
    private func detach() {
        if let session { history.end(.userExit, position: session.player.currentTime) }
        session?.onItemChange = nil
        surface = nil
        pip?.stopPictureInPicture()
        pip?.delegate = nil
        pip = nil
        pipPossibleObservation = nil
        isPictureInPicturePossible = false
        isPictureInPictureActive = false
        isMinimized = false
        nowPlaying.stop()
        cancellables.removeAll()
        UIApplication.shared.isIdleTimerDisabled = false
        self.session = nil
    }

    /// The full-screen cover went away without the close button (PiP start excluded).
    func presentationDismissed() {
        // Presented again before it was gone: what plays now is the new title.
        guard !isPictureInPictureActive, !isMinimized, !isPresented else { return }
        end()
        // The TV plays on without its remote control, which the mini bar brings back.
        if cast.isActive { isMinimized = true }
    }

    // MARK: - Observation

    private static func historyKind(_ session: any IOSPlaybackSession) -> String {
        session is IOSLivePlayback ? "live" : "vod"
    }

    private func observe(_ player: AetherPlayer) {
        player.$state
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak player = player] state in
                guard let self, let player else { return }
                switch state {
                case .playing: self.history.started(player.detailsHost)
                case .failed(let reason): self.history.failed(reason, position: player.currentTime)
                case .ended: self.history.end(.ended, position: player.currentTime)
                default: break
                }
            }
            .store(in: &cancellables)
        player.$screen
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.screenChanged(to: $0) }
            .store(in: &cancellables)
        player.$isStalled
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.history.stalled($0) }
            .store(in: &cancellables)

        player.$pictureInPictureSource
            .sink { [weak self] source in self?.updatePictureInPicture(source) }
            .store(in: &cancellables)

        // Now Playing and the idle timer follow transport changes, not clock ticks.
        Publishers.Merge5(
            player.$state.map { _ in () },
            player.$screen.map { _ in () },
            player.$rate.map { _ in () },
            player.$pendingSeekTarget.map { _ in () },
            player.$duration.map { _ in () }
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in self?.transportChanged() }
        .store(in: &cancellables)
    }

    private func transportChanged() {
        guard let player = session?.player else { return }
        let playing = player.state == .playing
        // With the picture on a TV this screen may lock; the Lock Screen has the controls.
        UIApplication.shared.isIdleTimerDisabled = playing && !player.screen.isElsewhere
        nowPlaying.update(
            elapsed: player.pendingSeekTarget ?? player.currentTime,
            duration: player.duration,
            rate: playing ? player.rate : 0
        )
        // Sample-buffer PiP re-reads paused state and range only when told.
        if let pip, pip.contentSource?.sampleBufferDisplayLayer != nil { pip.invalidatePlaybackState() }
    }

    private func startNowPlaying() {
        guard let session else { return }
        let defaults = UserDefaults.standard
        let back = Double(defaults.object(forKey: SkipLengthKeys.back) as? Int ?? 10)
        let forward = Double(defaults.object(forKey: SkipLengthKeys.forward) as? Int ?? 30)
        let item = session.nowPlayingItem
        nowPlaying.start(
            item,
            commands: IOSNowPlaying.Commands(
                play: { [weak self] in self?.session.map(IOSWatchTogether.play) },
                pause: { [weak self] in self?.session.map(IOSWatchTogether.pause) },
                skip: { [weak self] seconds in self?.session.map { IOSWatchTogether.skip($0, by: seconds) } },
                seek: item.isLive ? nil : { [weak self] time in self?.session.map { IOSWatchTogether.seek($0, to: time) } },
                next: item.isLive ? nil : { [weak self] in (self?.session as? IOSPlexPlayback)?.playNext() }
            ),
            skipBackward: back,
            skipForward: forward
        )
        transportChanged()
    }

    // MARK: - Picture in Picture

    private func updatePictureInPicture(_ source: AVPictureInPictureController.ContentSource?) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        applyPictureInPictureSource(source)
    }

    /// AVKit's layer view is fixed by the first source's kind, so a kind change builds a new controller.
    private func applyPictureInPictureSource(_ source: AVPictureInPictureController.ContentSource?) {
        let isSampleBuffer = source?.sampleBufferDisplayLayer != nil
        if let pip {
            if source != nil, isSampleBuffer != pipUsesSampleBuffer {
                // Mid-PiP the swap waits for DidStop, which applies the current source again.
                guard !isPictureInPictureActive, !pip.isPictureInPictureActive else { return }
                pip.delegate = nil
                pipPossibleObservation = nil
                self.pip = nil
            } else {
                // Keep a live window through the teardown's transient nil; a new layer replaces a dead one.
                if source != nil || !pip.isPictureInPictureActive { pip.contentSource = source }
                return
            }
        }
        guard let source else { return }
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        pipPossibleObservation = controller.publisher(for: \.isPictureInPicturePossible)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.isPictureInPicturePossible = $0 }
        pip = controller
        pipUsesSampleBuffer = isSampleBuffer
    }
}

extension IOSPlaybackController: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        isPictureInPictureActive = true
        session?.player.setPictureInPictureActive(true)
        isPresented = false
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        isRestoring = true
        guard !isPresented else {
            completionHandler(true)
            return
        }
        isPresented = true
        // Let the cover finish presenting so the window animates into it.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            completionHandler(true)
        }
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        isPictureInPictureActive = false
        session?.player.setPictureInPictureActive(false)
        // Re-apply anything withheld while the window was up.
        applyPictureInPictureSource(session?.player.pictureInPictureSource)
        defer { isRestoring = false }
        guard !isRestoring else { return }
        // The window's close button: end playback, or pause if the player is still on screen.
        if !isPresented {
            end()
        } else {
            session?.player.pause()
        }
    }
}

extension View {
    /// Applied once at the app root: presents the controller's player full screen.
    func iosPlaybackHost(_ controller: IOSPlaybackController) -> some View {
        modifier(IOSPlaybackHost(controller: controller))
    }
}

private struct IOSPlaybackHost: ViewModifier {
    @ObservedObject var controller: IOSPlaybackController

    func body(content: Content) -> some View {
        content
            .environmentObject(controller)
            .alert(
                "Couldn't Play",
                isPresented: Binding(get: { controller.playbackError != nil }, set: { if !$0 { controller.playbackError = nil } }),
                actions: { Button("OK") {} },
                message: { Text(controller.playbackError ?? "") }
            )
            .fullScreenCover(isPresented: $controller.isPresented, onDismiss: controller.presentationDismissed) {
                IOSPlaybackStage(controller: controller, cast: controller.cast)
            }
    }
}

/// The player, or the remote control of a Chromecast.
private struct IOSPlaybackStage: View {
    @ObservedObject var controller: IOSPlaybackController
    @ObservedObject var cast: IOSCastController

    var body: some View {
        if cast.isActive {
            IOSCastScreen(cast: cast, controller: controller)
        } else if let multiview = controller.multiview {
            IOSMultiviewScreen(multiview: multiview, controller: controller)
        } else if let session = controller.session {
            session.screen(controller)
        }
    }
}

/// The engine surface, re-parented into whichever screen is showing it.
struct IOSPlayerSurface: UIViewRepresentable {
    let surface: UIView?

    final class Container: UIView {
        override func layoutSubviews() {
            super.layoutSubviews()
            subviews.forEach { $0.frame = bounds }
        }
    }

    func makeUIView(context: Context) -> Container {
        let container = Container()
        container.backgroundColor = .black
        return container
    }

    func updateUIView(_ container: Container, context: Context) {
        guard let surface, surface.superview !== container else { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        container.addSubview(surface)
        container.setNeedsLayout()
    }
}
