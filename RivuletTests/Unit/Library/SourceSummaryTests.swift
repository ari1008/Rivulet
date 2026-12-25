// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class SourceSummaryTests: XCTestCase {
    private func source(_ id: String, height: Int) -> MediaSource {
        let video = VideoTrack(id: "v\(id)", codec: "hevc", profile: nil, level: nil, width: nil, height: height, frameRate: nil, bitrate: nil,
                               videoRange: .sdr, isDefault: true, scanType: nil)
        return MediaSource(id: id, container: "mkv", duration: 100, bitrate: nil, fileSize: nil, fileName: nil, versionName: nil,
                           videoResolution: height == 2160 ? "4k" : "\(height)", videoTracks: [video], audioTracks: [], subtitleTracks: [],
                           streamKind: .directPlay, streamURL: nil)
    }

    private func summary(_ current: [MediaSource], copies: [VersionPicker.Copy] = []) -> SourceSummary? {
        SourceSummary(server: "Plex", options: VersionPicker.options(current: current, currentServer: "Plex", copies: copies), copies: copies)
    }

    private func copy(on server: String, height: Int) -> VersionPicker.Copy {
        VersionPicker.Copy(item: JellyfinFixtures.mediaItem(server), server: server, sources: [source(server, height: height)])
    }

    func test_nothingToPickWithOneFile() {
        XCTAssertNil(summary([source("1", height: 1080)]))
    }

    func test_versionsOfOneServer() throws {
        let found = try XCTUnwrap(summary([source("1", height: 1080), source("2", height: 2160)]))
        XCTAssertEqual(found.current, "Plex, 4K")
        XCTAssertEqual(found.otherServers, [])
        XCTAssertEqual(found.fileCount, 2)
    }

    /// Play stays on the copy on screen, even beside a better one.
    func test_otherServersEachOnce() throws {
        let copies = [copy(on: "Emby", height: 2160), copy(on: "Plex", height: 720)]
        let found = try XCTUnwrap(summary([source("1", height: 1080)], copies: copies))
        XCTAssertEqual(found.current, "Plex, 1080p")
        XCTAssertEqual(found.otherServers, ["Emby"])
    }
}
