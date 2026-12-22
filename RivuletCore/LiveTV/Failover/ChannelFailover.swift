// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Picks the next copy of a station when the one being watched stops. Each copy is tried once,
/// so a station that is down everywhere ends in the usual failure instead of a loop.
nonisolated struct ChannelFailover {
    /// Off keeps the viewer on the channel they chose.
    static let enabledKey = "liveTVSwitchesCopies"
    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    enum Cut {
        /// The stream died or was refused.
        case stopped
        /// The stream is too heavy or too slow to watch: a lighter copy is the better bet.
        case tooSlow
        /// The source refused for lack of a free connection: its other copies would be refused too.
        case sourceBusy
    }

    private var tried: Set<String> = []
    /// How many copies were left since the viewer chose, or since the picture last held.
    var copiesLeft: Int { tried.count }
    private var busySources: Set<String> = []

    /// The closest copy not tried yet, or nil when none is left. `excluding` holds channels
    /// that may not be used, such as the other tiles of a multiview.
    mutating func next(after channel: UnifiedChannel, cut: Cut, copies: [UnifiedChannel],
                       excluding: Set<String> = []) -> UnifiedChannel? {
        tried.insert(channel.id)
        if cut == .sourceBusy { busySources.insert(channel.sourceId) }
        return Self.ranked(copies, after: channel, cut: cut).first {
            !tried.contains($0.id) && !busySources.contains($0.sourceId) && !excluding.contains($0.id)
        }
    }

    /// The viewer chose a channel, or the picture has held: every copy may be tried again.
    mutating func reset() {
        tried = []
        busySources = []
    }

    /// Tells the viewer why the channel changed.
    static func notice(from stopped: UnifiedChannel, to copy: UnifiedChannel, cut: Cut = .stopped) -> String {
        if cut == .tooSlow {
            guard let folder = LiveGroupOrder.trimmed(copy.groupTitle) else { return String(localized: "\(stopped.name) is too slow. Now on \(copy.name).") }
            return String(localized: "\(stopped.name) is too slow. Now on \(copy.name), from \(folder).")
        }
        guard let folder = LiveGroupOrder.trimmed(copy.groupTitle) else { return String(localized: "\(stopped.name) stopped. Now on \(copy.name).") }
        return String(localized: "\(stopped.name) stopped. Now on \(copy.name), from \(folder).")
    }

    /// The nearest picture quality first, the better one of two as near, then another folder:
    /// a provider often loses a whole folder at once. After a slow stream: the next quality down,
    /// then the same one elsewhere, and a better one last.
    private static func ranked(_ copies: [UnifiedChannel], after channel: UnifiedChannel, cut: Cut) -> [UnifiedChannel] {
        if cut == .tooSlow {
            let quality = weight(channel)
            let keyed = copies.enumerated().map { index, copy in
                let other = weight(copy)
                let group = other < quality ? 0 : other == quality ? 1 : 2
                return (copy: copy, key: (group, abs(other - quality), isSameFolder(copy, channel) ? 1 : 0, index))
            }
            return keyed.sorted { $0.key < $1.key }.map(\.copy)
        }
        let quality = rank(channel)
        let keyed = copies.enumerated().map { index, copy in
            let other = rank(copy)
            return (copy: copy, key: (abs(other - quality), other < quality ? 1 : 0, isSameFolder(copy, channel) ? 1 : 0, index))
        }
        return keyed.sorted { $0.key < $1.key }.map(\.copy)
    }

    private static func rank(_ channel: UnifiedChannel) -> Int {
        ChannelName(channel).quality?.rawValue ?? -1
    }

    /// A name without a quality is taken for HD, the usual one.
    private static func weight(_ channel: UnifiedChannel) -> Int {
        (ChannelName(channel).quality ?? .hd).rawValue
    }

    private static func isSameFolder(_ one: UnifiedChannel, _ other: UnifiedChannel) -> Bool {
        one.sourceId == other.sourceId && one.groupTitle == other.groupTitle
    }
}
