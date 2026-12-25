// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation
import Testing
@testable import Rivulet

/// What a start no longer waits for: the skip markers, the server's play session, a second speed test.
@MainActor
struct QuickStartTests {
    @MainActor
    private final class HeldReporter: Rivulet.ProgressReporter {
        private(set) var events: [String] = []
        private var held: CheckedContinuation<Void, Never>?
        var isOpening: Bool { held != nil }
        func release() { held?.resume(); held = nil }

        func start(position: TimeInterval) async throws {
            await withCheckedContinuation { held = $0 }
            events.append("start")
        }
        func progress(position: TimeInterval) async { events.append("progress") }
        func paused(at position: TimeInterval) async { events.append("paused") }
        func stopped(at position: TimeInterval) async { events.append("stopped") }
    }

    private func stub() -> StubMediaProvider {
        let provider = StubMediaProvider(id: "provider:test", kind: .emby)
        let source = MediaSource(id: "source", container: "mkv", duration: 100, bitrate: nil,
                                 fileSize: nil, fileName: nil, videoResolution: nil, videoTracks: [],
                                 audioTracks: [], subtitleTracks: [], streamKind: .directPlay,
                                 streamURL: URL(string: "https://media.invalid/video.mkv"))
        provider.detailResult = MediaItemDetail(
            item: JellyfinFixtures.mediaItem("item", providerID: provider.id), tagline: nil, genres: [], studios: [],
            cast: [], directors: [], writers: [], chapters: [], mediaSources: [source],
            trailerURL: nil, contentRating: nil, nextEpisode: nil, collections: [])
        provider.streamResult = StreamInfo(source: source, playSessionID: "session", trackInfoAvailable: true)
        provider.extrasResult = PlaybackExtras(markers: [PlaybackMarker(kind: .intro, start: 1, end: 20)])
        return provider
    }

    private func start(_ backend: ProviderBackend, _ provider: StubMediaProvider) async throws -> PlexPlaybackRequest {
        try await backend.firstPlayback(of: JellyfinFixtures.mediaItem("item", providerID: provider.id),
                                        fromBeginning: true, quality: .original)
    }

    @Test func markersAreReadAfterTheStart() async throws {
        let provider = stub()
        let backend = ProviderBackend(provider: provider)
        let request = try await start(backend, provider)
        #expect(request.markers.isEmpty)
        #expect(request.markersPending)
        #expect(!provider.playbackCalls.contains { $0.hasPrefix("extras") })
        #expect(await backend.markers(for: request).map(\.type) == ["intro"])
    }

    @Test func aReloadKeepsTheMarkersAlreadyRead() async throws {
        let provider = stub()
        let backend = ProviderBackend(provider: provider)
        var request = try await start(backend, provider)
        let unread = try await backend.reloadedPlayback(of: request, quality: .original, plan: .original, at: 50, streams: nil)
        #expect(unread.markersPending)
        request.markers = await backend.markers(for: request)
        request.markersPending = false
        let read = try await backend.reloadedPlayback(of: request, quality: .original, plan: .original, at: 50, streams: nil)
        #expect(read.markers.count == 1)
        #expect(!read.markersPending)
    }

    @Test(.timeLimit(.minutes(1)))
    func theVideoDoesNotWaitForTheSessionButItsReportsDo() async throws {
        let provider = stub(), reporter = HeldReporter()
        provider.reporter = reporter
        let backend = ProviderBackend(provider: provider)
        let request = try await start(backend, provider)
        await backend.openPlaySession(request)
        let stop = Task { await backend.stopTranscode(request) }
        while !reporter.isOpening { await Task.yield() }
        #expect(reporter.events.isEmpty)
        reporter.release()
        await stop.value
        #expect(reporter.events == ["start", "stopped"])
    }

    @Test(.timeLimit(.minutes(1)))
    func openingTwiceStillHoldsTheReportsUntilTheSessionIsOpen() async throws {
        let provider = stub(), reporter = HeldReporter()
        provider.reporter = reporter
        let backend = ProviderBackend(provider: provider)
        let request = try await start(backend, provider)
        await backend.openPlaySession(request)
        while !reporter.isOpening { await Task.yield() }
        await backend.openPlaySession(request)
        // Time for a second opening, which has nothing to do, to finish first.
        try await Task.sleep(for: .milliseconds(50))
        let stop = Task { await backend.stopTranscode(request) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(reporter.events.isEmpty)
        reporter.release()
        await stop.value
        #expect(reporter.events == ["start", "stopped"])
    }

    @Test func aSpeedServesItsServerAndNetworkForTenMinutes() throws {
        let film = try #require(URL(string: "https://one.invalid:8096/a")), other = try #require(URL(string: "https://one.invalid:8096/b"))
        let elsewhere = try #require(URL(string: "https://two.invalid:8096/a"))
        let now = Date(), speeds = RecentLinkSpeed()
        speeds.note(30_000, for: film, network: "wifi", at: now)
        #expect(speeds.reading(for: other, network: "wifi", now: now + 599)?.kbps == 30_000)
        #expect(speeds.reading(for: other, network: "wifi", now: now + 600) == nil)
        #expect(speeds.reading(for: other, network: "cellular", now: now) == nil)
        #expect(speeds.reading(for: elsewhere, network: "wifi", now: now) == nil)
        speeds.forget()
        #expect(speeds.reading(for: other, network: "wifi", now: now) == nil)
    }
}
