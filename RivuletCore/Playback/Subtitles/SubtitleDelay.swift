// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// How late (positive) or early (negative) a title's subtitles are drawn, kept per title or per added file.
nonisolated enum SubtitleDelay {
    /// One stepper press, in seconds.
    static let step: Double = 0.1
    /// Largest delay either way. The engine keeps image subtitles this far behind and ahead.
    static let max: Double = 15

    private static let mapKey = "subtitleDelayByMedia"

    /// 0 when never adjusted.
    static func value(forKey key: String, defaults: UserDefaults = .standard) -> Double {
        clamped((defaults.dictionary(forKey: mapKey) as? [String: Double])?[key] ?? 0)
    }

    /// 0 removes the entry, so the map only holds what was adjusted.
    static func set(_ value: Double, forKey key: String, defaults: UserDefaults = .standard) {
        var map = (defaults.dictionary(forKey: mapKey) as? [String: Double]) ?? [:]
        map[key] = abs(value) < step / 2 ? nil : value
        defaults.set(map, forKey: mapKey)
    }

    /// One decimal, so repeated steps can't drift (0.30000000000000004), within `max` either way.
    static func rounded(_ value: Double) -> Double { clamped((value * 10).rounded() / 10) }

    /// "0.0s", "+0.3s", "-1.2s": the stepper's centre label.
    static func formatted(_ value: Double) -> String {
        abs(value) < step / 2 ? "0.0s" : String(format: "%+.1fs", value)
    }

    private static func clamped(_ value: Double) -> Double { Swift.min(Swift.max(value, -max), max) }
}
