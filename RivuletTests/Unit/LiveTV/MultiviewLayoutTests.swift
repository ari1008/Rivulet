// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class MultiviewLayoutTests: XCTestCase {
    private let wide = CGRect(x: 0, y: 0, width: 1360, height: 1000)
    private let tall = CGRect(x: 0, y: 0, width: 1000, height: 1360)

    private func check(_ frames: [CGRect], in area: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        for (index, frame) in frames.enumerated() {
            XCTAssertTrue(area.insetBy(dx: -0.5, dy: -0.5).contains(frame), "outside", file: file, line: line)
            XCTAssertEqual(frame.width / frame.height, 16 / 9, accuracy: 0.01, file: file, line: line)
            for other in frames[(index + 1)...] {
                XCTAssertFalse(frame.insetBy(dx: 1, dy: 1).intersects(other), "overlap", file: file, line: line)
            }
        }
    }

    func test_everyCountFitsWithoutOverlap() {
        for area in [wide, tall] {
            for count in 1...4 {
                let grid = MultiviewLayout.frames(count: count, in: area, gap: 8)
                XCTAssertEqual(grid.count, count)
                check(grid, in: area)
                for main in 0..<count { check(MultiviewLayout.frames(count: count, main: main, in: area, gap: 8), in: area) }
            }
        }
    }

    func test_twoStackInATallWindow() {
        let frames = MultiviewLayout.frames(count: 2, in: tall, gap: 8)
        XCTAssertEqual(frames[0].minX, frames[1].minX)
        XCTAssertGreaterThan(frames[1].minY, frames[0].maxY)
    }

    func test_fourAreTwoByTwoOnAWideWindow() {
        let frames = MultiviewLayout.frames(count: 4, in: wide, gap: 8)
        XCTAssertEqual(Set(frames.map(\.minX)).count, 2)
        XCTAssertEqual(Set(frames.map(\.minY)).count, 2)
    }

    func test_theMainPictureIsTheBiggest() {
        for area in [wide, tall] {
            let frames = MultiviewLayout.frames(count: 3, main: 1, in: area, gap: 8)
            XCTAssertGreaterThan(frames[1].width, frames[0].width)
            XCTAssertGreaterThan(frames[1].width, frames[2].width)
        }
    }
}

final class StreamShortageTests: XCTestCase {
    private let channel = UnifiedChannel(id: "a", sourceType: .xtream, sourceId: "s", name: "A")

    func test_onlyTheSameSourceCounts() {
        XCTAssertNil(StreamShortage.check(adding: channel, running: ["t", "t"], limit: 1, sourceName: "S"))
        XCTAssertEqual(StreamShortage.check(adding: channel, running: ["t", "s"], limit: 1, sourceName: "S")?.limit, 1)
    }

    func test_anUnknownOrZeroLimitHoldsNothingBack() {
        XCTAssertNil(StreamShortage.check(adding: channel, running: ["s", "s"], limit: nil, sourceName: "S"))
        XCTAssertNil(StreamShortage.check(adding: channel, running: ["s", "s"], limit: 0, sourceName: "S"))
    }

    func test_multiviewNeedsRoomForTwo() {
        XCTAssertFalse(StreamShortage.allowsMultiview(limits: [1]))
        XCTAssertTrue(StreamShortage.allowsMultiview(limits: [2]))
        XCTAssertTrue(StreamShortage.allowsMultiview(limits: [nil]))
        XCTAssertTrue(StreamShortage.allowsMultiview(limits: [0]))
        XCTAssertTrue(StreamShortage.allowsMultiview(limits: [1, 1]))
        XCTAssertTrue(StreamShortage.allowsMultiview(limits: []))
    }

    func test_theLastStreamIsAllowed() {
        XCTAssertNil(StreamShortage.check(adding: channel, running: ["s"], limit: 2, sourceName: "S"))
    }
}
