// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class OneStreamDownloadsTests: XCTestCase {
    private func record(_ id: String, _ providerID: String = "iptv:a", mark: AdultMark? = nil) -> DownloadRecord {
        var record = DownloadRecord(id: id, providerID: providerID, itemID: id, sourceID: "1", quality: "original",
                                    state: .waitingForServer, item: DownloadFixtures.item(id, providerID: providerID),
                                    metadata: PlexMetadata(ratingKey: id))
        record.adultMark = mark
        return record
    }

    // MARK: Whose turn it is

    func testOneAtATimePerSubscription() {
        let pending = [record("1"), record("2"), record("3", "iptv:b"), record("4", "plex:srv")]
        XCTAssertEqual(DownloadRules.waitingForTheLine(pending, carrying: [], isTaken: false), ["2": .waitingForTurn])
        XCTAssertEqual(DownloadRules.waitingForTheLine(pending, carrying: ["iptv:a"], isTaken: false),
                       ["1": .waitingForTurn, "2": .waitingForTurn])
    }

    func testAllIPTVWaitsDuringPlayback_serversDoNot() {
        let pending = [record("1"), record("3", "iptv:b"), record("4", "plex:srv")]
        XCTAssertEqual(DownloadRules.waitingForTheLine(pending, carrying: [], isTaken: true),
                       ["1": .waitingForPlayback, "3": .waitingForPlayback])
    }

    func testARefusingPanelIsAskedLessAndLessThenLeftAlone() {
        var pace = RefusalPace()
        let now = Date(timeIntervalSince1970: 0)
        XCTAssertTrue(pace.refused(at: now))
        XCTAssertEqual(pace.waitsUntil.timeIntervalSince(now), 30)
        XCTAssertTrue(pace.refused(at: now))
        XCTAssertEqual(pace.waitsUntil.timeIntervalSince(now), 60)
        for _ in 3..<RefusalPace.limit { XCTAssertTrue(pace.refused(at: now)) }
        XCTAssertFalse(pace.refused(at: now))
    }

    // MARK: The line

    func testTakingStopsDownloadsAndTheLastReleaseFreesIt() async {
        let line = SubscriptionLine(settling: .zero)
        var stops = 0, freed = 0
        line.giveUp = { stops += 1; return true }
        line.freed = { freed += 1 }
        let film = NSObject(), channel = NSObject()
        await line.take(for: film)
        await line.take(for: channel)
        XCTAssertEqual(stops, 2)
        line.release(film)
        line.release(film)
        XCTAssertTrue(line.isTaken)
        XCTAssertEqual(freed, 0)
        line.release(channel)
        XCTAssertFalse(line.isTaken)
        XCTAssertEqual(freed, 1)
        line.release(channel)
        XCTAssertEqual(freed, 1)
    }

    // MARK: Adult lock

    func testADownloadStaysBehindTheAdultLock() {
        let porn = ChannelFolder(sourceId: "a", title: "XXX"), films = ChannelFolder(sourceId: "a", title: "Films")
        let up = AdultShield(isUp: true, folders: [porn])
        XCTAssertTrue(record("1", mark: AdultMark(folders: [porn], isAdult: true)).isHidden(by: up))
        XCTAssertTrue(record("1", mark: AdultMark(folders: [porn], isAdult: true)).isHidden(by: AdultShield(isUp: true)), "with the source not read yet")
        XCTAssertFalse(record("1", mark: AdultMark(folders: [films], isAdult: false)).isHidden(by: up))
        XCTAssertTrue(record("1").isHidden(by: up), "hidden until its place is known")
        XCTAssertFalse(record("1", "plex:srv").isHidden(by: up))
        XCTAssertFalse(record("1", mark: AdultMark(folders: [porn], isAdult: true)).isHidden(by: AdultShield()))
        XCTAssertFalse(record("1", mark: AdultMark(folders: [porn], isAdult: true)).isHidden(by: AdultShield(isUp: true, cleared: [porn])))
    }

    func testARecordKeepsItsPlace_andAnOldOneStillReads() throws {
        let marked = record("1", mark: AdultMark(folders: [ChannelFolder(sourceId: "a", title: "XXX")], isAdult: true))
        let data = try JSONEncoder().encode(marked)
        XCTAssertEqual(try JSONDecoder().decode(DownloadRecord.self, from: data).adultMark, marked.adultMark)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        old["adultMark"] = nil
        XCTAssertNil(try JSONDecoder().decode(DownloadRecord.self, from: JSONSerialization.data(withJSONObject: old)).adultMark)
    }
}
