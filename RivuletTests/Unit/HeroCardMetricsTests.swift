// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class HeroCardMetricsTests: XCTestCase {
    func test_aShelfAllInSight_leavesThePageAtItsTop() {
        XCTAssertEqual(HeroCardMetrics.restingOffset(shelfBottom: 1000, viewport: 1080), 0)
    }

    func test_aTallShelf_scrollsJustEnoughToShow() {
        XCTAssertEqual(HeroCardMetrics.restingOffset(shelfBottom: 1200, viewport: 1080), 160)
    }

    /// Continue Watching is the usual first shelf.
    @MainActor func test_theCard_leavesRoomForContinueWatching() {
        XCTAssertLessThan(HeroCardMetrics.bottom + HeroCardMetrics.shelfGap + MediaRowMetrics.cwHeight, 1080)
    }
}
