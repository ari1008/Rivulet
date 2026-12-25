// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import CoreGraphics

/// The featured title's card: under the top bar, from margin to margin, with the first shelf in sight below it.
/// The picture sits behind the collection view and the text in a cell of it, so both read the card here.
enum HeroCardMetrics {
    static let top: CGFloat = ShellPillMetrics.contentClearance
    static let side: CGFloat = MediaRowMetrics.rowLeading
    static let height: CGFloat = 510
    static let cornerRadius: CGFloat = 36
    /// From the card's edge to its text and buttons.
    static let inset: CGFloat = 64
    static let bottomInset: CGFloat = 44
    static let dotsBottomInset: CGFloat = 6
    static let shelfGap: CGFloat = 28
    /// Room under the first shelf when it scrolls into sight.
    private static let shelfMargin: CGFloat = 40

    static var bottom: CGFloat { top + height }

    /// Where the page rests while the first shelf holds focus: at its top when the whole shelf shows there,
    /// else just far enough to show it.
    static func restingOffset(shelfBottom: CGFloat, viewport: CGFloat) -> CGFloat {
        max(0, shelfBottom + shelfMargin - viewport)
    }
}
