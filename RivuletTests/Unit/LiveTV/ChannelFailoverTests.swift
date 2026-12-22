// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class ChannelFailoverTests: XCTestCase {
    private func channel(_ name: String, folder: String, source: String = "s") -> UnifiedChannel {
        UnifiedChannel(id: "\(source)/\(folder)/\(name)", sourceType: .xtream, sourceId: source, name: name, groupTitle: folder)
    }

    private lazy var hd = channel("FR: TF1 HD", folder: "TNT")
    private lazy var sameFolder = channel("FR: TF1 HD BACKUP", folder: "TNT")
    private lazy var otherFolder = channel("FR: TF1 HD", folder: "SPORT")
    private lazy var heavier = channel("FR: TF1 4K", folder: "4K")
    private lazy var lighter = channel("FR: TF1 SD", folder: "SD")
    private lazy var otherSource = channel("FR: TF1 SD", folder: "TNT", source: "t")

    private func order(from start: UnifiedChannel, _ copies: [UnifiedChannel]) -> [String] {
        var failover = ChannelFailover(), current = start, ids: [String] = []
        while let next = failover.next(after: current, cut: .stopped, copies: copies) {
            ids.append(next.id)
            current = next
        }
        return ids
    }

    func test_theNearestQualityFirstFromAnotherFolderWhenThereIsOne() {
        XCTAssertEqual(order(from: hd, [heavier, hd, sameFolder, lighter, otherFolder]),
                       [otherFolder, sameFolder, lighter, heavier].map(\.id))
    }

    func test_betterRatherThanWorseWhenAsNear() {
        let fullHD = channel("FR: TF1 FHD", folder: "FHD")
        XCTAssertEqual(order(from: hd, [lighter, fullHD]).first, fullHD.id)
    }

    func test_aSlowStreamGoesDownThenSidewaysThenUp() {
        let fullHD = channel("FR: TF1 FHD", folder: "FHD"), plain = channel("FR: TF1", folder: "TNT")
        var failover = ChannelFailover(), current = fullHD, ids: [String] = []
        let fullHDElsewhere = channel("FR: TF1 FHD", folder: "SPORT")
        while let next = failover.next(after: current, cut: .tooSlow, copies: [heavier, fullHD, fullHDElsewhere, plain, lighter]) {
            ids.append(next.id)
            current = next
        }
        XCTAssertEqual(ids, [plain, lighter, fullHDElsewhere, heavier].map(\.id))
        XCTAssertEqual(failover.copiesLeft, 5)
    }

    func test_aStationThatIsDownEverywhereEnds() {
        XCTAssertEqual(order(from: hd, [hd, otherFolder, lighter]).count, 2)
        XCTAssertEqual(order(from: hd, [hd]), [])
    }

    func test_aBusySourceRulesOutItsOtherCopies() {
        var failover = ChannelFailover()
        XCTAssertEqual(failover.next(after: hd, cut: .sourceBusy, copies: [hd, otherFolder, otherSource])?.id, otherSource.id)
        XCTAssertNil(failover.next(after: otherSource, cut: .stopped, copies: [hd, otherFolder, otherSource]))
    }

    func test_resetAllowsEveryCopyAgain() {
        var failover = ChannelFailover()
        _ = failover.next(after: hd, cut: .sourceBusy, copies: [hd, otherFolder])
        failover.reset()
        XCTAssertEqual(failover.next(after: hd, cut: .stopped, copies: [hd, otherFolder])?.id, otherFolder.id)
    }

    func test_channelsAlreadyOnScreenAreSkipped() {
        var failover = ChannelFailover()
        XCTAssertEqual(failover.next(after: hd, cut: .stopped, copies: [hd, otherFolder, lighter], excluding: [otherFolder.id])?.id, lighter.id)
    }
}

final class StreamWatchTests: XCTestCase {
    /// Feeds one sample a second and gives the seconds at which verdicts came.
    private func verdicts(_ samples: [StreamWatch.Health]) -> [Int: StreamWatch.Verdict] {
        var watch = StreamWatch(), found: [Int: StreamWatch.Verdict] = [:]
        for (second, health) in samples.enumerated() { found[second] = watch.sample(health, at: Double(second)) }
        return found
    }

    func test_aSlowStartGetsMoreTimeThanAStall() {
        XCTAssertEqual(verdicts(Array(repeating: .waiting, count: 40)), [8: .tooSlow])
        XCTAssertEqual(verdicts([.playing] + Array(repeating: .waiting, count: 8)), [6: .tooSlow])
    }

    func test_eachCopyLeftGivesTheNextOneMoreTime() {
        XCTAssertEqual((0...5).map(StreamWatch.startLimit(copiesLeft:)), [8, 13, 18, 23, 25, 25])
    }

    func test_oneBreakAfterAnotherIsTooSlow() {
        let limping = Array(repeating: [StreamWatch.Health.waiting, .waiting, .waiting, .playing, .playing, .playing, .playing], count: 8).flatMap { $0 }
        let found = verdicts([.playing] + limping)
        XCTAssertEqual(found.values.first, .tooSlow)
        XCTAssertEqual(found.keys.min(), 15)
    }

    func test_aPictureThatStandsStillIsAStall() {
        var watch = StreamWatch(), found: [Int: StreamWatch.Verdict] = [:]
        for second in 0..<20 { found[second] = watch.sample(.playing, position: Double(min(second, 5)), at: Double(second)) }
        XCTAssertEqual(found, [13: .tooSlow])
    }

    func test_aCoarseClockIsNotAStall() {
        var watch = StreamWatch()
        for second in 0..<59 { XCTAssertNil(watch.sample(.playing, position: Double(second / 2), at: Double(second))) }
    }

    func test_aShortStallIsForgotten() {
        let stall = Array(repeating: StreamWatch.Health.waiting, count: 4)
        XCTAssertEqual(verdicts([.playing] + stall + Array(repeating: .playing, count: 30) + stall), [:])
    }

    func test_pausingIsNotAStall() {
        XCTAssertEqual(verdicts([.playing] + Array(repeating: .paused, count: 100)), [:])
    }

    func test_aMinuteOfPictureIsSteadyOnce() {
        XCTAssertEqual(verdicts(Array(repeating: .playing, count: 130)), [60: .steady])
    }

    func test_timeSpentSuspendedIsNotAStall() {
        var watch = StreamWatch()
        _ = watch.sample(.playing, at: 0)
        XCTAssertNil(watch.sample(.waiting, at: 1))
        XCTAssertNil(watch.sample(.waiting, at: 3600))
    }

    func test_aFailureCountsAtOnce() {
        XCTAssertEqual(verdicts([.failed]), [0: .stopped])
    }
}
