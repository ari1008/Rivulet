// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Tells a stream that has stopped from one that is only slow, from regular samples of the player.
nonisolated struct StreamWatch {
    enum Health { case playing, waiting, paused, failed }
    enum Verdict { case stopped, steady }

    /// A first picture can take a while: some providers need 12 s for the first segments.
    static let startLimit: TimeInterval = 25
    static let stallLimit: TimeInterval = 15
    /// After this long without a break the stream is trusted again.
    static let steadyAfter: TimeInterval = 60
    /// Time the app spent suspended is not time the stream spent stalled.
    private static let longestStep: TimeInterval = 2

    private var hasPlayed = false
    private var waited: TimeInterval = 0
    private var played: TimeInterval = 0
    private var lastSample: TimeInterval?

    /// Each verdict is given once; a new stream needs a new watch.
    mutating func sample(_ health: Health, at now: TimeInterval) -> Verdict? {
        let step = min(max(0, now - (lastSample ?? now)), Self.longestStep)
        lastSample = now
        switch health {
        case .playing:
            hasPlayed = true
            waited = 0
            let before = played
            played += step
            return before < Self.steadyAfter && played >= Self.steadyAfter ? .steady : nil
        case .waiting:
            played = 0
            let limit = hasPlayed ? Self.stallLimit : Self.startLimit
            let before = waited
            waited += step
            return before < limit && waited >= limit ? .stopped : nil
        case .paused:
            waited = 0
            return nil
        case .failed:
            return .stopped
        }
    }
}
