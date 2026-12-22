// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

final class CastStreamTests: XCTestCase {
    // MARK: - Addresses

    private func query(_ url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }) { first, second in first + "|" + second }
    }

    func testEmbyAddressAsksForWhatEveryChromecastReads() throws {
        let url = try XCTUnwrap(URL(string: "http://h/videos/1/master.m3u8?api_key=k&videocodec=hevc,h264&AudioCodec=ac3&SubtitleStreamIndex=3"))
        let values = query(CastStreamURL.make(url, headers: [:], token: ""))
        XCTAssertEqual(values["VideoCodec"], "h264")
        XCTAssertNil(values["videocodec"])
        XCTAssertEqual(values["AudioCodec"], "aac")
        XCTAssertEqual(values["SubtitleStreamIndex"], "3")
        XCTAssertEqual(values["api_key"], "k")
    }

    func testPlexAddressCarriesItsHeaders() throws {
        let url = try XCTUnwrap(URL(string: "http://h:32400/video/:/transcode/universal/start.m3u8?path=/library/metadata/1&offset=90&X-Plex-Client-Profile-Extra=x"))
        let values = query(CastStreamURL.make(url, headers: ["X-Plex-Client-Identifier": "id", "Accept": "a"], token: "t+t"))
        XCTAssertEqual(values["X-Plex-Token"], "t+t")
        XCTAssertEqual(values["X-Plex-Client-Identifier"], "id")
        XCTAssertEqual(values["offset"], "90")
        XCTAssertEqual(values["subtitles"], "burn")
        XCTAssertNil(values["Accept"])
        XCTAssertNil(values["X-Plex-Client-Profile-Extra"])
    }

    // MARK: - Playlists

    func testProviderPlaylistGoesThroughTheRelay() throws {
        let base = try XCTUnwrap(URL(string: "https://p.example/live/index.m3u8?k=1"))
        let text = "#EXTM3U\r\n#EXT-X-KEY:METHOD=AES-128,URI=\"/key\"\r\n#EXTINF:4,\r\nseg/1.ts\r\n"
        let lines = CastPlaylist.rewriting(text, from: base, relay: CastRelay.name).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines[1], "#EXT-X-KEY:METHOD=AES-128,URI=\"\(CastRelay.name(for: try XCTUnwrap(URL(string: "https://p.example/key"))))\"")
        XCTAssertEqual(CastRelay.address(from: lines[3])?.absoluteString, "https://p.example/live/seg/1.ts")
    }

    func testRelayRefusesOtherAddresses() throws {
        XCTAssertNil(CastRelay.address(from: "index.m3u8"))
        XCTAssertNil(CastRelay.address(from: CastRelay.name(for: URL(fileURLWithPath: "/etc/hosts"))))
    }

    func testLivePlaylistKeepsTheNewestSegments() {
        let segments = (0..<9).map { TSSegmenter.Segment(number: $0, duration: 4.2, data: Data(), isDiscontinuous: $0 == 5) }
        let text = CastPlaylist.live(segments)
        XCTAssertTrue(text.contains("#EXT-X-TARGETDURATION:5\n#EXT-X-MEDIA-SEQUENCE:3\n"))
        XCTAssertTrue(text.contains("#EXT-X-DISCONTINUITY\n#EXTINF:4.200,\nsegment-5.ts\n"))
        XCTAssertFalse(text.contains("segment-2.ts"))
    }

    // MARK: - Segments

    /// One packet; `payload` is padded through its adaptation field, as real streams do.
    private func packet(pid: Int, start: Bool = false, key: Bool = false, _ payload: [UInt8]) -> [UInt8] {
        let padding = 188 - 4 - payload.count
        var field: [UInt8] = []
        if padding > 0 { field = [UInt8(padding - 1)] + (padding > 1 ? [key ? 0x40 : 0] : []) }
        field += Array(repeating: 0xFF, count: max(0, padding - field.count))
        return [0x47, UInt8(pid >> 8) | (start ? 0x40 : 0), UInt8(pid & 0xFF), padding > 0 ? 0x30 : 0x10] + field + payload
    }

    private func tables(video: UInt8 = 0x1B) -> [UInt8] {
        let programmes: [UInt8] = [0, 0, 0xB0, 13, 0, 1, 0xC1, 0, 0, 0, 1, 0xE1, 0x00, 1, 2, 3, 4]
        let programme: [UInt8] = [0, 2, 0xB0, 23, 0, 1, 0xC1, 0, 0, 0xE1, 0x01, 0xF0, 0,
                                  0x0F, 0xE1, 0x02, 0xF0, 0, video, 0xE1, 0x01, 0xF0, 0, 1, 2, 3, 4]
        return packet(pid: 0, start: true, programmes) + packet(pid: 0x100, start: true, programme)
    }

    private func frame(at seconds: Double, key: Bool) -> [UInt8] {
        let t = UInt64(seconds * 90_000)
        let time: [UInt8] = [0x21 | UInt8(t >> 29 & 0x0E), UInt8(t >> 22 & 0xFF), UInt8(t >> 14 & 0xFE) | 1,
                             UInt8(t >> 7 & 0xFF), UInt8(t << 1 & 0xFE) | 1]
        return packet(pid: 0x101, start: true, key: key, [0, 0, 1, 0xE0, 0, 0, 0x80, 0x80, 5] + time + [9, 9, 9, 9])
    }

    private func stream(_ times: [Double], keyEvery: Int = 2) -> Data {
        Data(tables() + times.enumerated().flatMap { frame(at: $1, key: $0 % keyEvery == 0) })
    }

    func testCutsOnKeyFramesAndOpensWithTheTables() {
        var segmenter = TSSegmenter(target: 4)
        var segments: [TSSegmenter.Segment] = []
        let data = stream((0...13).map(Double.init))
        // Uneven pieces, as a network gives them.
        for start in stride(from: 0, to: data.count, by: 1_000) {
            segments += segmenter.append(Data(data[start..<min(start + 1_000, data.count)]))
        }
        XCTAssertEqual(segments.map(\.number), [0, 1, 2])
        XCTAssertEqual(segments.map(\.duration), [4, 4, 4])
        for segment in segments {
            XCTAssertEqual(segment.data.prefix(376), Data(tables()))
            XCTAssertEqual(segment.data.count, 188 * 6)
        }
        XCTAssertFalse(segmenter.isUnsupportedVideo)
    }

    func testClockJumpIsMarked() {
        var segmenter = TSSegmenter(target: 4)
        let segments = segmenter.append(stream([0, 1, 2, 3, 9_000, 9_001, 9_002, 9_003, 9_004]))
        XCTAssertEqual(segments.map(\.isDiscontinuous), [false, true])
        XCTAssertEqual(segments.map(\.duration), [3, 4])
    }

    func testReopenedSourceIsMarked() {
        var segmenter = TSSegmenter(target: 4)
        XCTAssertEqual(segmenter.append(stream([0, 1, 2, 3, 4])).count, 1)
        segmenter.restart()
        XCTAssertEqual(segmenter.append(stream([70, 71, 72, 73, 74])).map(\.isDiscontinuous), [true])
    }

    func testStreamWithoutKeyFramesIsStillCut() {
        var segmenter = TSSegmenter(target: 4, longest: 6)
        XCTAssertEqual(segmenter.append(stream((0...13).map(Double.init), keyEvery: 99)).map(\.duration), [6, 6])
    }

    func testHEVCIsRefused() {
        var segmenter = TSSegmenter()
        _ = segmenter.append(Data(tables(video: 0x24)))
        XCTAssertTrue(segmenter.isUnsupportedVideo)
    }
}
