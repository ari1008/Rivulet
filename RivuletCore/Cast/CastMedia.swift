// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

nonisolated enum CastError: LocalizedError, Equatable {
    case unreachable
    case unexpectedAnswer
    case cannotOpen
    case cannotPlay
    case noServerStream
    case unsupportedVideo

    var errorDescription: String? {
        switch self {
        case .unreachable: String(localized: "Couldn't reach the TV. Check that it is on and on the same Wi-Fi.")
        case .unexpectedAnswer: String(localized: "The TV gave an answer Rivulet doesn't understand.")
        case .cannotOpen: String(localized: "The TV didn't open its player.")
        case .cannotPlay: String(localized: "The TV couldn't play this.")
        case .noServerStream: String(localized: "A downloaded file can't be sent to a Chromecast. Play it from the server.")
        case .unsupportedVideo: String(localized: "A Chromecast can't read this channel's video format.")
        }
    }
}

/// What the receiver is asked to play.
nonisolated struct CastMedia: Equatable, Sendable {
    var url: URL
    var contentType = "application/x-mpegURL"
    var title: String
    var subtitle: String?
    var artworkURL: URL?
    var isLive = false
    var startTime: TimeInterval?
    var duration: TimeInterval?

    /// The `LOAD` request, without its request id.
    var loadRequest: [String: Any] {
        var metadata: [String: Any] = ["metadataType": 0, "title": title]
        if let subtitle { metadata["subtitle"] = subtitle }
        if let artworkURL { metadata["images"] = [["url": artworkURL.absoluteString]] }
        var media: [String: Any] = [
            "contentId": url.absoluteString,
            "contentType": contentType,
            "streamType": isLive ? "LIVE" : "BUFFERED",
            "metadata": metadata,
        ]
        if let duration, duration > 0, !isLive { media["duration"] = duration }
        var request: [String: Any] = ["type": "LOAD", "autoplay": true, "media": media]
        if let startTime, startTime > 0, !isLive { request["currentTime"] = startTime }
        return request
    }
}

/// The receiver's last word on what it plays.
nonisolated struct CastMediaStatus: Equatable, Sendable {
    enum State: String, Sendable { case idle = "IDLE", playing = "PLAYING", paused = "PAUSED", buffering = "BUFFERING", loading = "LOADING" }
    enum IdleReason: String, Sendable { case cancelled = "CANCELLED", interrupted = "INTERRUPTED", finished = "FINISHED", error = "ERROR" }

    var sessionID: Int
    var state: State
    var idleReason: IdleReason?
    var time: TimeInterval
    var rate: Double
    /// Sent only when the media changes, so it is carried from one status to the next.
    var duration: TimeInterval?
    var receivedAt: Date

    /// `previous` lends what this status leaves out for the same media session.
    init?(_ json: [String: Any], previous: CastMediaStatus?, at date: Date) {
        guard let sessionID = json["mediaSessionId"] as? Int,
              let state = (json["playerState"] as? String).flatMap(State.init) else { return nil }
        let previous = previous?.sessionID == sessionID ? previous : nil
        self.sessionID = sessionID
        self.state = state
        idleReason = (json["idleReason"] as? String).flatMap(IdleReason.init)
        time = json["currentTime"] as? Double ?? previous?.position(at: date) ?? 0
        rate = json["playbackRate"] as? Double ?? previous?.rate ?? 1
        duration = (json["media"] as? [String: Any])?["duration"] as? Double ?? previous?.duration
        receivedAt = date
    }

    /// Receivers report changes only, so the clock runs on from the last report.
    func position(at date: Date) -> TimeInterval {
        guard state == .playing else { return time }
        let now = time + max(0, date.timeIntervalSince(receivedAt)) * rate
        return duration.map { min(now, max($0, time)) } ?? now
    }
}

nonisolated struct CastVolume: Equatable, Sendable {
    var level: Double
    var isMuted: Bool
    /// A receiver with a fixed volume leaves it to the TV's own remote.
    var canChange: Bool
}

/// The `RECEIVER_STATUS` parts the app reads.
nonisolated struct CastReceiverStatus: Equatable, Sendable {
    struct App: Equatable, Sendable {
        let id: String
        let sessionID: String
        let transportID: String
    }

    var app: App?
    var volume: CastVolume?

    init(_ json: [String: Any]) {
        let status = json["status"] as? [String: Any] ?? [:]
        app = (status["applications"] as? [[String: Any]])?.first.flatMap {
            guard let id = $0["appId"] as? String, let session = $0["sessionId"] as? String,
                  let transport = $0["transportId"] as? String else { return nil }
            return App(id: id, sessionID: session, transportID: transport)
        }
        volume = (status["volume"] as? [String: Any]).flatMap {
            guard let level = $0["level"] as? Double else { return nil }
            return CastVolume(level: level, isMuted: $0["muted"] as? Bool ?? false,
                              canChange: $0["controlType"] as? String != "fixed")
        }
    }
}
