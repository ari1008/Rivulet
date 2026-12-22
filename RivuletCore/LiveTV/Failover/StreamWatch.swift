// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Tells a stream worth leaving from one that is only catching its breath, from regular samples of the player.
nonisolated struct StreamWatch {
    enum Health { case playing, waiting, paused, failed }
    enum Verdict {
        /// The stream is over.
        case stopped
        /// It may still run, but not well enough to watch: no first picture, a long stall, or one break after another.
        case tooSlow
        case steady
    }

    /// One long break, or short ones that add up, less a share of the time that played well.
    static let breaksLimit: TimeInterval = 6
    private static let forgivenPerSecond = 0.1
    /// The player can say it plays while the picture stands still.
    static let frozenAfter: TimeInterval = 3
    /// After this long without a break the stream is trusted again.
    static let steadyAfter: TimeInterval = 60
    /// Time the app spent suspended is not time the stream spent stalled.
    private static let longestStep: TimeInterval = 2

    /// How long the first picture may take. Longer for each copy already left, so a provider
    /// that is slow everywhere gets to start one of them.
    static func startLimit(copiesLeft: Int) -> TimeInterval { min(25, 8 + 5 * Double(copiesLeft)) }

    private let startLimit: TimeInterval
    private var hasPlayed = false
    private var hasReported = false
    private var waited: TimeInterval = 0
    private var breaks: TimeInterval = 0
    private var played: TimeInterval = 0
    private var unmoved: TimeInterval = 0
    private var lastPosition: Double?
    private var lastSample: TimeInterval?

    init(copiesLeft: Int = 0) { startLimit = Self.startLimit(copiesLeft: copiesLeft) }

    /// `position` is the player's clock. Without one, playing is taken at its word.
    /// Each wait gives one verdict; a new stream needs a new watch.
    mutating func sample(_ health: Health, position: Double? = nil, at now: TimeInterval) -> Verdict? {
        let step = min(max(0, now - (lastSample ?? now)), Self.longestStep)
        lastSample = now
        let moved = position == nil || (lastPosition != nil && position != lastPosition)
        lastPosition = position
        unmoved = moved || health != .playing ? 0 : unmoved + step
        switch health {
        case .playing where unmoved < Self.frozenAfter:
            guard moved else { return nil }
            hasPlayed = true
            waited = 0
            hasReported = false
            breaks = max(0, breaks - step * Self.forgivenPerSecond)
            let before = played
            played += step
            return before < Self.steadyAfter && played >= Self.steadyAfter ? .steady : nil
        case .playing, .waiting:
            played = 0
            if hasPlayed { breaks += step } else { waited += step }
            guard !hasReported, hasPlayed ? breaks >= Self.breaksLimit : waited >= startLimit else { return nil }
            hasReported = true
            breaks = 0
            return .tooSlow
        case .paused:
            waited = 0
            return nil
        case .failed:
            return .stopped
        }
    }
}
