// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class EventReplaysTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var event: SportEvent {
        SportEvent(id: "e", competitionId: "ligue-1", title: "Lyon - Lens", stage: nil, start: now.addingTimeInterval(-7200),
                   state: .finished, clock: nil, sides: [], isRace: false)
    }

    func test_theArchivedChannelReplaysTheProgrammesHours() throws {
        let channel = channel("FR| BEIN SPORTS 1 HD", archived: true)
        let replay = try XCTUnwrap(replays(on: channel, in: [channel]).first)
        XCTAssertEqual(replay.channel.id, channel.id)
        XCTAssertEqual(replay.url.absoluteString, "http://tv.test/play?utc=\(Int(now.timeIntervalSince1970) - 7800)&lutc=\(Int(now.timeIntervalSince1970))")
    }

    func test_aCopyThatKeepsAnArchiveStandsIn() {
        let shown = channel("FR| BEIN SPORTS 1 4K", archived: false), copy = channel("FR| BEIN SPORTS 1 HD", archived: true)
        XCTAssertEqual(replays(on: shown, in: [shown, copy]).map(\.channel.id), [copy.id])
        XCTAssertEqual(replays(on: shown, in: [shown]), [])
    }

    func test_theLogAnswersOnceTheGuideHasForgotten() {
        let channel = channel("FR| BEIN SPORTS 1 HD", archived: true)
        let logged = BroadcastLog.Entry(channelIds: [channel.id], start: now.addingTimeInterval(-7800), end: now.addingTimeInterval(-600))
        XCTAssertEqual(EventReplays.replays(of: event, broadcasts: [], logged: logged, channels: [channel], now: now).count, 1)
        XCTAssertEqual(EventReplays.replays(of: event, broadcasts: [], logged: nil, channels: [channel], now: now), [])
    }

    func test_nothingToReplayPastTheArchive() {
        let channel = channel("FR| BEIN SPORTS 1 HD", archived: true)
        XCTAssertNil(ChannelReplay(title: "", on: channel, from: now.addingTimeInterval(-3 * 86_400), to: now, now: now))
    }

    func test_aJumpOpensTheArchiveAtTheMinuteBefore() throws {
        let start = now.addingTimeInterval(-7200)
        let replay = try XCTUnwrap(ChannelReplay(title: "", on: channel("FR| BEIN SPORTS 1 HD", archived: true),
                                                 from: start, to: now.addingTimeInterval(3600), now: now))
        XCTAssertEqual(replay.duration, 7200, "a match in progress ends now")
        let jump = replay.opened(at: 1835, now: now)
        XCTAssertEqual(jump.offset, 1800)
        XCTAssertTrue(jump.url.absoluteString.contains("utc=\(Int(start.timeIntervalSince1970) + 1800)&"))
        XCTAssertEqual(replay.opened(at: 20, now: now).url, replay.url)
        XCTAssertEqual(replay.opened(at: 99_999, now: now).offset, 7140)
    }

    func test_aJumpAheadNeverGoesBack() throws {
        let replay = try XCTUnwrap(ChannelReplay(title: "", on: channel("FR| BEIN SPORTS 1 HD", archived: true),
                                                 from: now.addingTimeInterval(-7200), to: now, now: now))
        func start(jumpTo target: TimeInterval, from position: TimeInterval) -> TimeInterval? {
            replay.reopening(forJumpTo: target, from: position, now: now).map { replay.opened(at: $0, now: now).offset }
        }
        XCTAssertEqual(start(jumpTo: 1835, from: 100), 1800)
        XCTAssertEqual(start(jumpTo: 42, from: 12), 60, "its own minute began before the picture")
        XCTAssertEqual(start(jumpTo: 1000, from: 1100), 960)
        XCTAssertNil(start(jumpTo: 7190, from: 7170), "no minute is left")
    }

    private func replays(on channel: UnifiedChannel, in channels: [UnifiedChannel]) -> [ChannelReplay] {
        let program = UnifiedProgram(id: "p", channelId: channel.id, title: "Football", startTime: now.addingTimeInterval(-7800),
                                     endTime: now.addingTimeInterval(-600))
        return EventReplays.replays(of: event, broadcasts: [Broadcast(channel: channel, program: program, language: .french)],
                                    logged: nil, channels: channels, now: now)
    }

    private func channel(_ name: String, archived: Bool) -> UnifiedChannel {
        UnifiedChannel(id: name, sourceType: .genericM3U, sourceId: "s", name: name, streamURL: URL(string: "http://tv.test/play"),
                       archive: archived ? ChannelArchive(catchup: "shift", days: "2", source: nil) : nil)
    }
}
