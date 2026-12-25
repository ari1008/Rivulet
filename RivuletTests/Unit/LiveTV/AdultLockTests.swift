// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class AdultLockTests: XCTestCase {
    private final class Box { var code: String? }

    private let suite = "AdultLockTests"
    private var defaults: UserDefaults!
    private var box: Box!
    private let porn = ChannelFolder(sourceId: "a", title: "XXX")
    private let horror = ChannelFolder(sourceId: "a", title: "HORROR 18+")
    private let mixed = ChannelFolder(sourceId: "a", title: "VARIOUS")

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        box = Box()
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func lock(isActive: Bool = true) -> AdultLock {
        let lock = AdultLock(defaults: defaults, vault: .init(read: { [box] in box?.code }, write: { [box] in box?.code = $0; return true }),
                             isActive: isActive)
        lock.note(AdultContent.Found(folders: [porn], mixed: [mixed]), from: "channels")
        return lock
    }

    // MARK: Recognition

    func testNamesOfPornography() {
        for name in ["XXX", "FR | ADULTES", "Adults Only", "[+18] Adult", "UK: XXX VIP", "Porno", "PORNHUB", "Film X", "VOD - Films X",
                     "Érotique", "Dorcel TV", "FOR ADULTS (18+)"] {
            XCTAssertTrue(AdultContent.isNamed(name), name)
        }
    }

    func testAnAgeRatingIsNotPornography() {
        for name in ["18+", "Horreur +18", "Horror 18", "Interdit aux moins de 16 ans", "Thriller", "Adult Swim", "Young Adult", "Adult Animation",
                     "Sans adultes", "Films X-Men", "Xbox", "Adulthood", "Essex", "Films", "Canal+ 18"] {
            XCTAssertFalse(AdultContent.isNamed(name), name)
        }
    }

    func testAFolderHalfMarkedIsAdult_oneTitleIsNot() {
        let titles: [(folders: [ChannelFolder], isAdult: Bool)] = [
            ([horror], true), ([horror], false), ([mixed], true), ([mixed], false), ([mixed], false), ([porn], false),
        ]
        XCTAssertEqual(AdultContent.found(in: titles), .init(folders: [horror, porn], mixed: [mixed]))
    }

    // MARK: Lock

    func testHiddenBeforeAnyCodeExists() {
        let lock = lock()
        XCTAssertTrue(lock.needsCode)
        XCTAssertTrue(lock.shield.hides([porn], isAdult: false))
        XCTAssertTrue(lock.shield.hides([mixed], isAdult: true))
        XCTAssertFalse(lock.shield.hides([mixed], isAdult: false))
        XCTAssertFalse(lock.shield.hides([horror], isAdult: false))
        XCTAssertEqual(lock.open(with: "1234"), .wrongCode)
    }

    func testTheCodeOpensItUntilLockedAgain() {
        let lock = lock()
        XCTAssertFalse(lock.create(code: "12"))
        XCTAssertTrue(lock.create(code: "1234"))
        XCTAssertFalse(lock.shield.hides([porn], isAdult: true))
        XCTAssertTrue(lock.lockAgain())
        XCTAssertTrue(lock.shield.hides([porn], isAdult: false))
        XCTAssertFalse(lock.create(code: "9999"), "a second code would open what the first one shut")
        XCTAssertFalse(lock.changeCode(to: "9999"))
        XCTAssertEqual(lock.open(with: "0000"), .wrongCode)
        XCTAssertEqual(lock.open(with: "1234"), .opened)
        XCTAssertFalse(lock.shield.isUp)
    }

    func testACodeLeftByAnEarlierInstallDoesNotCount() {
        box.code = "7777"
        XCTAssertTrue(lock().needsCode)
        XCTAssertTrue(lock().create(code: "1234"))
        XCTAssertFalse(lock().needsCode, "kept for the next launch")
    }

    func testMistakesAreCorrectedBothWays() {
        let first = lock()
        first.choose(.adult, for: horror)
        XCTAssertTrue(first.shield.hides([horror], isAdult: false), "shutting one away needs no code")
        first.choose(.notAdult, for: porn)
        XCTAssertTrue(first.shield.hides([porn], isAdult: false), "letting one out does")

        XCTAssertTrue(first.create(code: "1234"))
        first.choose(.notAdult, for: porn)
        first.choose(.notAdult, for: mixed)
        first.choose(.automatic, for: horror)
        let next = lock()
        XCTAssertFalse(next.shield.hides([porn], isAdult: true), "remembered at the next launch")
        XCTAssertFalse(next.shield.hides([mixed], isAdult: true))
        XCTAssertFalse(next.shield.hides([horror], isAdult: false))
        XCTAssertEqual(next.choice(for: porn), .notAdult)
    }

    func testRemovingTheLastSourceForgetsTheCode() {
        let lock = lock()
        XCTAssertTrue(lock.create(code: "1234"))
        lock.forget(sourceId: "b", isLast: false)
        XCTAssertFalse(lock.needsCode)
        lock.forget(sourceId: "a", isLast: true)
        XCTAssertTrue(lock.needsCode)
        XCTAssertNil(box.code)
        XCTAssertTrue(lock.shield.isUp)
    }

    func testAChildNeverOpensIt() {
        let lock = lock()
        XCTAssertTrue(lock.create(code: "1234"))
        lock.lockAgain()
        lock.isForChild = { true }
        XCTAssertNotEqual(lock.open(with: "1234"), .opened)
        XCTAssertFalse(lock.locksSomething, "nothing says it is there")
        XCTAssertTrue(lock.shield.hides([porn], isAdult: true))
    }

    func testAnAppThatCannotOpenItHidesNothing() {
        XCTAssertFalse(lock(isActive: false).shield.hides([porn], isAdult: true))
        XCTAssertFalse(lock(isActive: false).locksSomething)
    }

    func testChannels() {
        let shield = lock().shield
        func channel(_ folder: String?, isAdult: Bool? = nil) -> UnifiedChannel {
            UnifiedChannel(id: "1", sourceType: .xtream, sourceId: "a", name: "X", groupTitle: folder, isAdult: isAdult)
        }
        XCTAssertTrue(shield.hides(channel(" XXX ")))
        XCTAssertTrue(shield.hides(channel(nil, isAdult: true)))
        XCTAssertFalse(shield.hides(channel("HORROR 18+")))
        XCTAssertEqual(channel("XXX", isAdult: true).renamed("Y").withLogo(nil).withGroupRank(3).isAdult, true)
    }
}
