// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The one programme on top of the viewer's Live TV page.
nonisolated struct FeaturedProgramme: Equatable, Sendable {
    let channel: UnifiedChannel
    /// Nil when the guide says nothing of the channel: it then shows alone.
    let program: UnifiedProgram?
    /// Set when it is there for a match the viewer follows.
    var match: SportEvent?

    var title: String { match?.name ?? program?.displayTitle ?? channel.name }

    /// A followed match being played comes first, then the channel watched last, the favorites, and the other
    /// channels watched lately. One with something on goes before one the guide says nothing of.
    static func pick(match: LiveMatch?, recent: [UnifiedChannel], favorites: [UnifiedChannel],
                     isAllowed: (UnifiedChannel) -> Bool, current: (UnifiedChannel) -> UnifiedProgram?) -> FeaturedProgramme? {
        if let match, isAllowed(match.channel) {
            return FeaturedProgramme(channel: match.channel, program: current(match.channel), match: match.event)
        }
        let candidates = (recent.prefix(1) + favorites + recent.dropFirst()).filter(isAllowed)
        for channel in candidates {
            if let program = current(channel), program.isRealProgramme {
                return FeaturedProgramme(channel: channel, program: program)
            }
        }
        return candidates.first.map { FeaturedProgramme(channel: $0, program: nil) }
    }
}

/// A match being played, and the channel that shows it.
nonisolated struct LiveMatch: Equatable, Sendable {
    let event: SportEvent
    let channel: UnifiedChannel
}
