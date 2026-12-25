// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class SoonSaveTests: XCTestCase {
    private var value = 0
    private var saved: [Int] = []

    private func ask(_ soon: SoonSave) { soon.ask { self.saved.append(self.value) } }

    func test_changesThatKeepComingDoNotPutTheSaveOff() async throws {
        let soon = SoonSave(delay: .milliseconds(200))
        for step in 1...20 where saved.isEmpty {
            value = step
            ask(soon)
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(saved.count, 1)
        XCTAssertLessThan(try XCTUnwrap(saved.first), 20)
    }

    func test_aBurstIsOneSaveOfItsLastValue() async throws {
        let soon = SoonSave(delay: .milliseconds(50))
        for step in 1...3 { value = step; ask(soon) }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(saved, [3])
    }

    func test_leavingSavesAtOnceAndOnlyOnce() async throws {
        let soon = SoonSave(delay: .milliseconds(100))
        value = 1
        ask(soon)
        await soon.saveNow()
        await soon.saveNow()
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(saved, [1])
    }

    func test_aCancelledSaveNeverRuns() async throws {
        let soon = SoonSave(delay: .milliseconds(50))
        ask(soon)
        soon.cancel()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(saved.isEmpty)
    }
}
