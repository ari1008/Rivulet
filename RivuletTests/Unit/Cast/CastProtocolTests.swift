// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Network
import XCTest
@testable import Rivulet

final class CastProtocolTests: XCTestCase {
    private let long = CastMessage(source: "sender-0", destination: "receiver-0", namespace: "n",
                                   payload: String(repeating: "é", count: 300))

    func testMessageSurvivesTheWireInAnyCut() throws {
        let short = CastMessage(source: "a", destination: "b", namespace: "c", payload: #"{"type":"PING"}"#)
        let wire = long.framed() + short.framed()
        for size in [1, 7, wire.count] {
            var buffer = CastMessageBuffer(), found: [CastMessage] = []
            for start in stride(from: 0, to: wire.count, by: size) {
                found += try buffer.append(Data(wire[start..<min(start + size, wire.count)]))
            }
            XCTAssertEqual(found, [long, short])
        }
    }

    func testKnownBytes() {
        let bytes = CastMessage(source: "a", destination: "b", namespace: "c", payload: "d").framed()
        XCTAssertEqual([UInt8](bytes), [0, 0, 0, 16, 8, 0, 0x12, 1, 97, 0x1A, 1, 98, 0x22, 1, 99, 0x28, 0, 0x32, 1, 100])
    }

    func testCutMessageAndForeignStreamAreRefused() {
        XCTAssertNil(CastMessage(body: long.framed().dropFirst(4).dropLast(1)))
        var buffer = CastMessageBuffer()
        XCTAssertThrowsError(try buffer.append(Data("HTTP/1.1 400".utf8)))
    }

    func testPositionRunsOnBetweenReports() throws {
        let start = Date()
        let playing = try XCTUnwrap(CastMediaStatus(
            ["mediaSessionId": 1, "playerState": "PLAYING", "currentTime": 10.0, "media": ["duration": 60.0]], previous: nil, at: start))
        XCTAssertEqual(playing.position(at: start.addingTimeInterval(5)), 15, accuracy: 0.001)
        XCTAssertEqual(playing.position(at: start.addingTimeInterval(500)), 60, accuracy: 0.001)

        let paused = try XCTUnwrap(CastMediaStatus(
            ["mediaSessionId": 1, "playerState": "PAUSED", "currentTime": 20.0], previous: playing, at: start))
        XCTAssertEqual(paused.position(at: start.addingTimeInterval(5)), 20)
        XCTAssertEqual(paused.duration, 60)

        let other = CastMediaStatus(["mediaSessionId": 2, "playerState": "PLAYING"], previous: paused, at: start)
        XCTAssertNil(other?.duration)
    }

    func testReceiverStatus() {
        let status = CastReceiverStatus(["status": [
            "applications": [["appId": "CC1AD845", "sessionId": "s", "transportId": "t"]],
            "volume": ["level": 0.5, "muted": true, "controlType": "fixed"],
        ]])
        XCTAssertEqual(status.app, .init(id: "CC1AD845", sessionID: "s", transportID: "t"))
        XCTAssertEqual(status.volume, CastVolume(level: 0.5, isMuted: true, canChange: false))
        XCTAssertNil(CastReceiverStatus([:]).app)
    }

    func testLoadRequest() throws {
        let url = try XCTUnwrap(URL(string: "http://h/a.m3u8"))
        let film = CastMedia(url: url, title: "Film", startTime: 12, duration: 60).loadRequest
        XCTAssertEqual(film["currentTime"] as? Double, 12)
        XCTAssertEqual((film["media"] as? [String: Any])?["streamType"] as? String, "BUFFERED")
        let live = CastMedia(url: url, title: "Channel", isLive: true, startTime: 12).loadRequest
        XCTAssertNil(live["currentTime"])
        XCTAssertEqual((live["media"] as? [String: Any])?["streamType"] as? String, "LIVE")
    }

    func testSpeakersAreLeftOut() {
        func device(_ txt: [String: String]) -> CastDevice? {
            CastDevice(serviceName: "x", txt: txt, endpoint: .hostPort(host: "h", port: 8009))
        }
        XCTAssertNil(device(["ca": "2052", "fn": "Speaker"]))
        XCTAssertEqual(device(["ca": "465413", "fn": "TV"])?.name, "TV")
        XCTAssertEqual(device([:])?.name, "x")
    }
}
