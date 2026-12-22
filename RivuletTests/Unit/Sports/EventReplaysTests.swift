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
