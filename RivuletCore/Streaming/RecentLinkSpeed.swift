// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// The last speed measured to each server. Measuring reads 4 MB before anything plays, so on Auto
/// one reading serves every title started in the next 10 minutes on the same network.
@MainActor
final class RecentLinkSpeed {
    static let shared = RecentLinkSpeed()
    nonisolated static let lifetime: TimeInterval = 600

    private var readings: [String: (kbps: Int, at: Date)] = [:]

    func reading(for url: URL, network: String = NetworkPathMonitor.shared.interfaceKind,
                        now: Date = Date()) -> (kbps: Int, at: Date)? {
        readings[key(url, network)].flatMap { now.timeIntervalSince($0.at) < Self.lifetime ? $0 : nil }
    }

    func note(_ kbps: Int, for url: URL, network: String = NetworkPathMonitor.shared.interfaceKind, at date: Date = Date()) {
        readings[key(url, network)] = (kbps, date)
    }

    /// The video stalled: what was measured no longer holds.
    func forget() { readings = [:] }

    private func key(_ url: URL, _ network: String) -> String {
        "\(network) \(url.host() ?? ""):\(url.port ?? 0)"
    }
}
