// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Drives one Cast device: opens Google's standard player on it, loads media and sends the controls.
/// What the device says back is published as it says it.
@MainActor
final class CastClient {
    /// Google's own player, present on every device; it needs no account and no developer registration.
    static let playerAppID = "CC1AD845"
    private static let answerLimit: Duration = .seconds(15)

    let device: CastDevice
    private(set) var media: CastMediaStatus? { didSet { onMedia?(media) } }
    private(set) var volume: CastVolume? { didSet { if volume != oldValue { onVolume?(volume) } } }

    var onMedia: ((CastMediaStatus?) -> Void)?
    var onVolume: ((CastVolume?) -> Void)?
    /// The connection dropped, or someone else took the TV or closed the player.
    var onEnded: ((Ending) -> Void)?

    enum Ending { case lost, playerClosed }

    private let makeChannel: () -> CastChannel
    private var channel: CastChannel?
    private var player: CastReceiverStatus.App?
    /// The media being replaced: what the TV still says about it is not about the next one.
    private var leavingSessionID: Int?
    private var lastRequestID = 0
    private var waiting: [Int: CheckedContinuation<[String: Any], Error>] = [:]

    init(device: CastDevice) {
        self.device = device
        makeChannel = { CastChannel(endpoint: device.endpoint) }
    }

    var localAddress: String? { channel?.localAddress }

    // MARK: - Session

    /// Connects and opens the player, or joins it when it is still open from before.
    func start() async throws {
        let channel = makeChannel()
        channel.onMessage = { [weak self] in self?.handle($0) }
        channel.onLost = { [weak self] in self?.end(.lost) }
        self.channel = channel
        try await channel.open()
        var status = CastReceiverStatus(try await ask(["type": "GET_STATUS"], of: .receiver))
        if status.app?.id != Self.playerAppID {
            status = CastReceiverStatus(try await ask(["type": "LAUNCH", "appId": Self.playerAppID], of: .receiver))
        }
        guard let app = status.app, app.id == Self.playerAppID else { throw CastError.cannotOpen }
        player = app
        channel.connect(to: app.transportID)
    }

    /// Leaves the device. `closingPlayer` puts the TV back on its home screen; without it the film plays on.
    func stop(closingPlayer: Bool) {
        if closingPlayer, let player {
            send(["type": "STOP", "sessionId": player.sessionID], to: .receiver)
        }
        player = nil
        let channel = channel
        self.channel = nil
        failWaiting(CancellationError())
        // The last request has to leave before the connection closes.
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            channel?.close()
        }
    }

    // MARK: - Controls

    /// Forgets what plays before something else is prepared: its stream may stop at once, and the TV reports that as an error.
    func leaveMedia() {
        guard let media else { return }
        leavingSessionID = media.sessionID
        self.media = nil
    }

    /// Returns once the TV has taken the media; playing starts a little later.
    func load(_ request: CastMedia) async throws {
        leaveMedia()
        let answer = try await ask(request.loadRequest, of: .player)
        guard answer["type"] as? String == "MEDIA_STATUS" else { throw CastError.cannotPlay }
    }

    /// Asks what is playing, after joining a player that was already open.
    func refreshMedia() async throws {
        _ = try await ask(["type": "GET_STATUS"], of: .player)
    }

    func play() { control(["type": "PLAY"]) }
    func pause() { control(["type": "PAUSE"]) }
    func seek(to time: TimeInterval) { control(["type": "SEEK", "currentTime": max(0, time)]) }

    func setVolume(_ level: Double) {
        send(["type": "SET_VOLUME", "volume": ["level": min(max(level, 0), 1)]], to: .receiver)
    }

    func setMuted(_ muted: Bool) {
        send(["type": "SET_VOLUME", "volume": ["muted": muted]], to: .receiver)
    }

    private func control(_ request: [String: Any]) {
        guard let media else { return }
        send(request.merging(["mediaSessionId": media.sessionID]) { $1 }, to: .player)
    }

    // MARK: - Messages

    private enum Party { case receiver, player }

    @discardableResult
    private func send(_ request: [String: Any], to party: Party) -> Int {
        lastRequestID += 1
        let message = request.merging(["requestId": lastRequestID]) { $1 }
        switch party {
        case .receiver:
            channel?.send(message, namespace: CastMessage.Namespace.receiver, to: CastChannel.device)
        case .player:
            if let player { channel?.send(message, namespace: CastMessage.Namespace.media, to: player.transportID) }
        }
        return lastRequestID
    }

    private func ask(_ request: [String: Any], of party: Party) async throws -> [String: Any] {
        let id = send(request, to: party)
        return try await withCheckedThrowingContinuation { continuation in
            waiting[id] = continuation
            Task { [weak self] in
                try? await Task.sleep(for: Self.answerLimit)
                self?.waiting.removeValue(forKey: id)?.resume(throwing: CastError.unreachable)
            }
        }
    }

    private func handle(_ message: CastMessage) {
        guard let json = try? JSONSerialization.jsonObject(with: Data(message.payload.utf8)) as? [String: Any],
              let type = json["type"] as? String else { return }
        switch type {
        case "RECEIVER_STATUS": receiverChanged(CastReceiverStatus(json))
        case "MEDIA_STATUS": mediaChanged(json)
        case "CLOSE" where message.source == player?.transportID: end(.playerClosed)
        default: break
        }
        // 0 marks a status the device sent by itself; LAUNCH_STATUS only says the player is on its way.
        if type != "LAUNCH_STATUS", let id = json["requestId"] as? Int, id != 0 { waiting.removeValue(forKey: id)?.resume(returning: json) }
    }

    private func receiverChanged(_ status: CastReceiverStatus) {
        if let volume = status.volume { self.volume = volume }
        if let player, status.app?.sessionID != player.sessionID { end(.playerClosed) }
    }

    private func mediaChanged(_ json: [String: Any]) {
        guard let status = (json["status"] as? [[String: Any]])?.first else { return }
        guard let next = CastMediaStatus(status, previous: media, at: Date()), next.sessionID != leavingSessionID else { return }
        media = next
    }

    private func end(_ ending: Ending) {
        guard channel != nil else { return }
        player = nil
        channel?.close()
        channel = nil
        failWaiting(CastError.unreachable)
        onEnded?(ending)
    }

    private func failWaiting(_ error: Error) {
        let all = waiting.values
        waiting = [:]
        all.forEach { $0.resume(throwing: error) }
    }
}
