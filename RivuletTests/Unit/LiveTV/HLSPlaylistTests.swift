// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class HLSPlaylistTests: XCTestCase {
    private let base = URL(string: "http://tv.example/live/a/index.m3u8?token=1")!

    func test_segmentsAreNumberedAndResolved() {
        let text = "#EXTM3U\r\n#EXT-X-TARGETDURATION:4\r\n#EXT-X-MEDIA-SEQUENCE:7\r\n#EXTINF:4,\r\ns7.ts\r\n#EXTINF:4,\r\n/x/s8.ts?k=2\r\n"
        var media = HLSPlaylist.Media()
        media.targetDuration = 4
        media.segments = [.init(sequence: 7, url: URL(string: "http://tv.example/live/a/s7.ts")!),
                          .init(sequence: 8, url: URL(string: "http://tv.example/x/s8.ts?k=2")!)]
        XCTAssertEqual(HLSPlaylist(text, at: base), .media(media))
    }

    func test_aMasterPlaylistOffersItsBestStreamFirst() {
        let text = """
        #EXTM3U
        #EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=9000000,BANDWIDTH=1000000,RESOLUTION=640x360
        low.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=8000000,CODECS="avc1,mp4a"
        high.m3u8
        """
        XCTAssertEqual(HLSPlaylist(text, at: base), .master([URL(string: "http://tv.example/live/a/high.m3u8")!,
                                                             URL(string: "http://tv.example/live/a/low.m3u8")!]))
    }

    func test_encryptionHeaderAndEndAreRead() {
        let text = "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"k\"\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXT-X-ENDLIST"
        guard case .media(let media) = HLSPlaylist(text, at: base) else { return XCTFail("not a media playlist") }
        XCTAssertTrue(media.isEncrypted)
        XCTAssertTrue(media.hasEnded)
        XCTAssertEqual(media.initialization?.lastPathComponent, "init.mp4")
    }

    func test_anythingElseIsNotAPlaylist() {
        XCTAssertNil(HLSPlaylist("<html>", at: base))
    }
}
