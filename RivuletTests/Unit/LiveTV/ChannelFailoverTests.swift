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
        XCTAssertEqual(verdicts(Array(repeating: .waiting, count: 40)), [25: .stopped])
        XCTAssertEqual(verdicts([.playing] + Array(repeating: .waiting, count: 30)), [15: .stopped])
    }

    func test_aShortStallIsForgotten() {
        let stall = Array(repeating: StreamWatch.Health.waiting, count: 10)
        XCTAssertEqual(verdicts([.playing] + stall + [.playing] + stall), [:])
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
