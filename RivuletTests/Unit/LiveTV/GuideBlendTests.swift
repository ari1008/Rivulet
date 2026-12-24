// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class GuideBlendTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let channel = UnifiedChannel(id: "c", sourceType: .xtream, sourceId: "s", name: "FR| TF1 FHD")

    /// `from` and `to` in minutes.
    private func program(_ title: String, _ from: Double, _ to: Double, description: String? = "About it") -> UnifiedProgram {
        UnifiedProgram(id: "c:\(Int(from))", channelId: "c", title: title, description: description,
                       startTime: start.addingTimeInterval(from * 60), endTime: start.addingTimeInterval(to * 60))
    }

    private func isThin(_ programs: [UnifiedProgram]) -> Bool {
        GuideBlend.isThin(programs, on: channel, from: start, to: start.addingTimeInterval(4 * 3600))
    }

    func test_aHoleIsFilled_andWhatIsKnownStays() {
        let blended = GuideBlend.blending([program("Own", 0, 60), program("Late", 120, 180)],
                                          with: [program("Other", 0, 60), program("Film", 60, 120), program("Other late", 120, 180)], on: channel)
        XCTAssertEqual(blended.map(\.title), ["Own", "Film", "Late"])
    }

    func test_aFillerIsCutToTheHole() {
        let blended = GuideBlend.blending([program("Own", 0, 60)], with: [program("Film", 30, 120), program("Next", 120, 150)], on: channel)
        XCTAssertEqual(blended.map(\.title), ["Own", "Film", "Next"])
        XCTAssertEqual(blended[1].startTime, start.addingTimeInterval(3600))
        XCTAssertEqual(Set(blended.map(\.id)).count, 3)
    }

    func test_slackBetweenTwoProgrammesIsNoHole() {
        let blended = GuideBlend.blending([program("A", 0, 57), program("B", 60, 120)], with: [program("Other", 0, 120)], on: channel)
        XCTAssertEqual(blended.map(\.title), ["A", "B"])
    }

    func test_standInsGiveWay() {
        let guide = [program("Film", 0, 90), program("Journal", 90, 120)]
        for title in ["No Information", "Pas d'informations", "TF1"] {
            XCTAssertEqual(GuideBlend.blending([program(title, 0, 240)], with: guide, on: channel).map(\.title), ["Film", "Journal"], title)
        }
    }

    func test_aBareTitleTakesTheOtherGuidesEntry_atItsOwnHours() {
        let blended = GuideBlend.blending([program("Football", 0, 120, description: nil)], with: [program("PSG - OM", 5, 115)], on: channel)
        XCTAssertEqual(blended.map(\.title), ["PSG - OM"])
        XCTAssertEqual(blended[0].startTime, start)
    }

    func test_whichListingsAreThin() {
        XCTAssertTrue(isThin([]))
        XCTAssertTrue(isThin([program("A", 0, 60)]))
        XCTAssertTrue(isThin([program("A", 0, 240, description: nil)]))
        XCTAssertTrue(isThin([program("No information", 0, 240)]))
        XCTAssertFalse(isThin([program("A", 0, 120), program("B", 125, 240)]))
    }
}
