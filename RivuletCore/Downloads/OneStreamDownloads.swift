// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Where an IPTV title sits in its subscription, so a download stays behind the adult lock with no catalog at hand.
nonisolated struct AdultMark: Codable, Sendable, Equatable {
    var folders: [ChannelFolder]
    /// Marked by the panel, or in a folder that looks adult.
    var isAdult: Bool
}

/// A provider with titles the adult lock may hide.
protocol AdultMarking: MediaProvider {
    /// Nil when the title is not known.
    func adultMark(of itemRef: MediaItemRef) async -> AdultMark?
}

extension DownloadRecord {
    /// An IPTV subscription gives one stream at a time, to a download as to a player (`MediaProvider.opensOneStream`).
    nonisolated var takesTheLine: Bool { kind == .iptv }

    nonisolated func isHidden(by shield: AdultShield) -> Bool {
        guard shield.isUp, kind == .iptv else { return false }
        return adultMark.map { shield.hides($0.folders, isAdult: $0.isAdult) } ?? true
    }
}

/// A panel that refuses a file is asked again later and later: asking every few seconds gets an account banned.
nonisolated struct RefusalPace: Equatable, Sendable {
    private(set) var refusals = 0
    private(set) var waitsUntil = Date.distantPast
    static let limit = 6

    /// False once it was refused too often.
    mutating func refused(at now: Date) -> Bool {
        refusals += 1
        waitsUntil = now.addingTimeInterval(min(30 * pow(2, Double(refusals - 1)), 600))
        return refusals < Self.limit
    }
}

extension DownloadRules {
    /// The IPTV downloads that must wait, and what they wait for: all of them while the line is taken, else all but the
    /// first of each subscription. `carrying` are the subscriptions with a transfer under way.
    static func waitingForTheLine(_ pending: [DownloadRecord], carrying: Set<String>, isTaken: Bool) -> [String: DownloadState] {
        var taken = carrying
        var waiting: [String: DownloadState] = [:]
        for record in pending where record.takesTheLine {
            if isTaken {
                waiting[record.id] = .waitingForPlayback
            } else if !taken.insert(record.providerID).inserted {
                waiting[record.id] = .waitingForTurn
            }
        }
        return waiting
    }
}
