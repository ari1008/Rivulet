// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import UIKit

/// Full-screen Live TV for a page with no corner player: Back closes the channel,
/// and multiview and the player hand their picture to each other.
@MainActor
enum LivePlayerPresenter {
    /// `page` is what the viewer saw around `channel`: the player leafs through it.
    static func play(_ channel: UnifiedChannel, on page: [UnifiedChannel] = [], from host: UIViewController) {
        present(LiveTVAetherPlayerViewController(channel: channel, page: page), from: host)
    }

    static func openMultiview(adding channel: UnifiedChannel, from host: UIViewController) {
        presentMultiview(adopting: nil, adding: channel, from: host)
    }

    private static func present(_ player: LiveTVAetherPlayerViewController, from host: UIViewController, animated: Bool = true) {
        player.modalPresentationStyle = .fullScreen
        player.onOpenMultiview = { [weak host] session in
            host.map { presentMultiview(adopting: session, adding: nil, from: $0) } ?? session.stop()
        }
        player.onWatchWithScores = { [weak host, weak player] in
            player?.openMultiview { session in
                host.map { presentMultiview(adopting: session, adding: nil, scores: true, from: $0) } ?? session.stop()
            }
        }
        host.present(player, animated: animated)
    }

    /// `session` is the full-screen channel, whose picture multiview takes over.
    private static func presentMultiview(adopting session: LiveTVSessionHandoff?, adding channel: UnifiedChannel?,
                                         scores: Bool = false, from host: UIViewController) {
        let multiview = LiveMultiviewViewController(adopting: session, adding: channel, sourceIdFilter: nil)
        multiview.entersFromFullScreen = session != nil
        multiview.startsWithScores = scores
        multiview.onWatchFullScreen = { [weak host] session in
            guard let host else { return session.stop() }
            present(LiveTVAetherPlayerViewController(channel: session.channel, adopting: session), from: host, animated: false)
        }
        host.present(multiview, animated: session == nil)
    }
}
