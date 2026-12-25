// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// An IPTV subscription often gives one stream at a time. What is watched or recorded takes it; downloads give it up
/// and carry on once it is free. One for all subscriptions, as a playlist and a login can be the same account.
@MainActor
final class SubscriptionLine {
    static let shared = SubscriptionLine()

    /// Weak, so a player that went away without a word does not hold the line for good.
    private let users = NSHashTable<AnyObject>.weakObjects()
    /// Stops the downloads. True when one was running.
    var giveUp: () async -> Bool = { false }
    var freed: () -> Void = {}
    /// Whether a download has it now.
    var isLent: () -> Bool = { false }
    /// How long a panel still counts a stream that was just closed.
    private let settling: Duration

    init(settling: Duration = .seconds(1)) { self.settling = settling }

    var isTaken: Bool { !users.allObjects.isEmpty }

    /// Returns once the stream can be opened.
    func take(for user: AnyObject) async {
        users.add(user)
        if await giveUp() { try? await Task.sleep(for: settling) }
    }

    func release(_ user: AnyObject) {
        guard users.contains(user) else { return }
        users.remove(user)
        if !isTaken { freed() }
    }
}
