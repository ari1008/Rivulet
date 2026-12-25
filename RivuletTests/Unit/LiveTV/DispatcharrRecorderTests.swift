// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

//
//  DispatcharrRecorderTests.swift
//  RivuletTests
//
//  Dispatcharr as a recorder for the channels of an Xtream subscription: no channel of its own, the join on the
//  subscription's stream id, what goes to the server, and what is said when it is off or in the way.
//

import XCTest
@testable import Rivulet

/// Answers by method and path; the test sets `answer`.
private final class StubServer: URLProtocol {
    nonisolated(unsafe) static var answer: (String, URLComponents) -> (Int, String) = { _, _ in (404, "") }
    nonisolated(unsafe) static var error: URLError?
    nonisolated(unsafe) static var requests: [(call: String, query: [String: String], raw: String, body: [String: Any])] = []
    nonisolated(unsafe) static var headers: [String: String] = [:]
    /// What a file holds, for the one call that isn't text.
    nonisolated(unsafe) static var file = Data()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let parts = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
        let call = "\(request.httpMethod ?? "GET") \(parts.path)"
        let query = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
        Self.requests.append((call, query, parts.percentEncodedQuery ?? "", Self.body(of: request)))
        Self.headers = request.allHTTPHeaderFields ?? [:]
        if let error = Self.error { client?.urlProtocol(self, didFailWithError: error); return }
        let (status, text) = Self.answer(call, parts)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: text == "file" ? Self.file : Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    /// URLProtocol sees the body as a stream.
    private static func body(of request: URLRequest) -> [String: Any] {
        guard let stream = request.httpBodyStream else { return [:] }
        stream.open()
        defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
}

/// A subscription that allows `limit` streams.
private final class StubSubscription: LiveTVProvider, @unchecked Sendable {
    let sourceType: LiveTVSourceType = .xtream
    let sourceId = "xtream:test"
    let displayName = "IPTV"
    let limit: Int?
    var inUse: Int?
    init(limit: Int?, inUse: Int? = nil) {
        self.limit = limit
        self.inUse = inUse
    }
    var isConnected: Bool { true }
    func fetchChannels() async throws -> [UnifiedChannel] { [] }
    func refreshChannels() async throws -> [UnifiedChannel] { [] }
    func fetchEPG(for channels: [UnifiedChannel], startDate: Date, endDate: Date) async throws -> [String: [UnifiedProgram]] { [:] }
    func getCurrentProgram(for channel: UnifiedChannel) async -> UnifiedProgram? { nil }
    func buildStreamURL(for channel: UnifiedChannel) -> URL? { nil }
    func streamLimit() async -> Int? { limit }
    func streamsInUse() async -> (open: Int, limit: Int)? { inUse.flatMap { open in limit.map { (open, $0) } } }
}

@MainActor
final class DispatcharrRecorderTests: XCTestCase {

    private let store = LiveTVDataStore.shared
    private let base = URL(string: "http://mac.test:9191")!
    private let streams = "GET /api/channels/streams/"
    private let channels = "GET /api/channels/channels/"
    private let fromStream = "POST /api/channels/channels/from-stream/"
    private let recordings = "GET /api/channels/recordings/"
    private let create = "POST /api/channels/recordings/"
    private let preview = "POST /api/channels/series-rules/preview/"

    override func setUp() {
        super.setUp()
        StubServer.requests = []
        StubServer.error = nil
        StubServer.answer = { _, _ in (404, "") }
    }

    override func tearDown() {
        store.setServerSource(nil, of: .dispatcharr)
        store.setServerSource(nil, of: .xtream)
        super.tearDown()
    }

    private var session: URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubServer.self]
        return URLSession(configuration: config)
    }

    private func recorder(token: String? = "key", showsChannels: Bool? = nil) -> IPTVProvider {
        IPTVProvider(dispatcharrURL: base, sourceId: "dispatcharr:test", displayName: "Mac", apiToken: token,
                     showsChannels: showsChannels, session: session)
    }

    private func channel(_ name: String = "FR| CANAL+ HD", stream: Int = 77, tvgId: String? = "canal.fr") -> UnifiedChannel {
        UnifiedChannel(id: "xtream:xtream:test:xc\(stream)", sourceType: .xtream, sourceId: "xtream:test", name: name, tvgId: tvgId)
    }

    private func program(on channel: UnifiedChannel, start: TimeInterval = 3600) -> UnifiedProgram {
        UnifiedProgram(id: "p", channelId: channel.id, title: "Le Film",
                       startTime: Date().addingTimeInterval(start), endTime: Date().addingTimeInterval(start + 3600))
    }

    /// The server's answers, by call; anything else is a 404.
    private func serve(_ answers: [String: String], status: [String: Int] = [:]) {
        StubServer.answer = { call, _ in
            guard let text = answers[call] else { return (status[call] ?? 404, "") }
            return (status[call] ?? 200, text)
        }
    }

    private func calls(_ call: String) -> Int { StubServer.requests.count { $0.call == call } }

    private func assertThrows(_ expected: DispatcharrDVRError, _ body: () async throws -> Void,
                              file: StaticString = #filePath, line: UInt = #line) async {
        do { try await body(); XCTFail("expected \(expected)", file: file, line: line) } catch {
            XCTAssertEqual(error as? DispatcharrDVRError, expected, file: file, line: line)
        }
    }

    // MARK: Recorder only

    func test_withAKey_recordsOnly_unlessToldOtherwise() {
        XCTAssertTrue(recorder().isRecorderOnly)
        XCTAssertTrue(recorder(showsChannels: false).isRecorderOnly)
        XCTAssertFalse(recorder(showsChannels: true).isRecorderOnly)
        XCTAssertFalse(recorder(token: nil).isRecorderOnly)
        XCTAssertFalse(recorder(token: nil, showsChannels: false).isRecorderOnly)
    }

    func test_recorder_neverAsksForPlaylistOrGuide() async throws {
        serve([recordings: "[]"])
        let provider = recorder()
        let listed = try await provider.fetchChannels() + provider.refreshChannels()
        let guide = try await provider.fetchEPG(for: [channel()], startDate: Date(), endDate: Date().addingTimeInterval(3600))
        XCTAssertTrue(listed.isEmpty)
        XCTAssertTrue(guide.isEmpty)
        XCTAssertTrue(StubServer.requests.isEmpty)
        let isConnected = await provider.isConnected
        XCTAssertTrue(isConnected)
        XCTAssertEqual(StubServer.requests.map(\.call), [recordings])
    }

    func test_savedAndSyncedSources_fromBeforeDecode() throws {
        let saved = #"{"id":"dispatcharr:http://d","type":"dispatcharr","name":"D","baseURL":"http://d"}"#
        XCTAssertNil(try JSONDecoder().decode(LiveTVDataStore.SourceConfiguration.self, from: Data(saved.utf8)).showsChannels)
        let synced = #"{"type":"dispatcharr","name":"D","baseURL":"http://d","secret":"k"}"#
        var body = try JSONDecoder().decode(LiveTVSyncBody.self, from: Data(synced.utf8))
        XCTAssertNil(body.showsChannels)
        body.showsChannels = true
        XCTAssertEqual(try JSONDecoder().decode(LiveTVSyncBody.self, from: JSONEncoder().encode(body)).showsChannels, true)
    }

    func test_signingIn_readsNoPlaylist() async throws {
        serve(["POST /api/accounts/token/": #"{"access":"a","refresh":"r"}"#], status: [recordings: 403])
        let connector = LiveTVSourceConnector(session: session)
        let request = try connector.serverRequest(address: "mac.test:9191", username: "u", password: "p", channelProfile: "")
        try? await connector.connect(request, name: "")
        XCTAssertFalse(StubServer.requests.isEmpty)
        XCTAssertFalse(StubServer.requests.contains { $0.call.contains("/output/") })
    }

    // MARK: Finding the channel

    func test_streamId_fromKeyAndPlaylistAddress() {
        XCTAssertEqual(channel(stream: 12).xtreamStreamId, 12)
        func m3u(_ address: String) -> Int? {
            UnifiedChannel(id: "m3u:x:a", sourceType: .genericM3U, sourceId: "x", name: "A", streamURL: URL(string: address)).xtreamStreamId
        }
        XCTAssertEqual(m3u("http://panel.test/live/user/pass/345.ts"), 345)
        XCTAssertEqual(m3u("http://panel.test/user/pass/345"), 345)
        XCTAssertNil(m3u("http://panel.test/news/index.m3u8"))
    }

    func test_join_isOnTheStreamId_neverOnTheNameAlone() async throws {
        serve([streams: #"{"results":[{"id":1,"name":"FR| CANAL+ HD","stream_id":76},{"id":2,"name":"FR| CANAL+ HD","stream_id":77}]}"#,
               channels: #"{"results":[{"id":10,"uuid":"a","name":"FR| CANAL+ HD","streams":[1]},{"id":11,"uuid":"b","name":"FR| CANAL+ HD","streams":[2]}]}"#,
               create: "{}"])
        let channel = channel()
        let program = program(on: channel)
        let option = LiveTVRecordOption(id: "o", title: "", scope: .single, payload: "once")
        let provider = recorder()
        try await provider.record(option, program: program, on: channel)
        let sent = try XCTUnwrap(StubServer.requests.last { $0.call == create }).body
        XCTAssertEqual(sent["channel"] as? String, "11")
        let properties = try XCTUnwrap(sent["custom_properties"] as? [String: Any])
        XCTAssertEqual(properties["tribune_channel"] as? String, channel.id)
        XCTAssertEqual((properties["program"] as? [String: Any])?["title"] as? String, "Le Film")
        // The plus is kept, and the whole list is never asked for.
        XCTAssertTrue(StubServer.requests[0].raw.contains("CANAL%2B"))
        XCTAssertEqual(calls("GET /api/channels/channels/summary/"), 0)
        // Found once, remembered.
        try await provider.record(option, program: program, on: channel)
        XCTAssertEqual(calls(streams), 1)

        serve([streams: #"{"results":[{"id":1,"name":"FR| CANAL+ HD","stream_id":76}]}"#])
        await assertThrows(.streamNotFound) { try await self.recorder().record(option, program: program, on: channel) }
    }

    func test_join_byGuideId_whenRenamed_andWithoutAStreamId() async throws {
        StubServer.answer = { call, parts in
            let isByGuide = parts.queryItems?.contains { $0.name == "tvg_id" && $0.value == "canal.fr" } == true
            switch call {
            case self.streams:
                return (200, isByGuide ? #"{"results":[{"id":5,"name":"Canal","stream_id":null,"url":"http://p.test/live/u/p/77.ts"}]}"# : #"{"results":[]}"#)
            case self.channels: return (200, #"{"results":[{"id":50,"uuid":"c","streams":[5]}]}"#)
            case self.create: return (201, "{}")
            default: return (404, "")
            }
        }
        try await recorder().record(channel(), minutes: 30)
        XCTAssertEqual(StubServer.requests.last { $0.call == create }?.body["channel"] as? String, "50")
    }

    func test_best_prefersTheSameNameStillInThePlaylist() {
        let list = [DispatcharrSourceStream(id: 1, name: "A", providerId: 7, isStale: true),
                    DispatcharrSourceStream(id: 2, name: "B", providerId: 7),
                    DispatcharrSourceStream(id: 3, name: "A", providerId: 7)]
        XCTAssertEqual(DispatcharrSourceStream.best(list, id: 7, name: "A")?.id, 3)
        XCTAssertEqual(DispatcharrSourceStream.best(Array(list.prefix(2)), id: 7, name: "A")?.id, 2)
        XCTAssertNil(DispatcharrSourceStream.best(list, id: 8, name: "A"))
    }

    func test_noChannelYet_isMadeOnlyWhenRecording() async throws {
        let answers = [streams: #"{"results":[{"id":2,"name":"FR| CANAL+ HD","stream_id":77}]}"#, channels: #"{"results":[]}"#,
                       fromStream: #"{"id":90,"uuid":"n","streams":[2]}"#, create: "{}"]
        serve(answers)
        let channel = channel()
        let provider = recorder()
        let options = try await provider.recordOptions(for: program(on: channel), on: channel)
        XCTAssertEqual(options.map(\.payload), ["once"])
        XCTAssertEqual(calls(fromStream), 0)
        try await provider.record(options[0], program: program(on: channel), on: channel)
        XCTAssertEqual(StubServer.requests.last { $0.call == fromStream }?.body["stream_id"] as? Int, 2)
        XCTAssertEqual(StubServer.requests.last { $0.call == create }?.body["channel"] as? String, "90")

        serve(answers, status: [fromStream: 403])
        await assertThrows(.needsAdministrator) { try await self.recorder().record(channel, minutes: 30) }
    }

    func test_noProgramme_recordsWithoutOne() async throws {
        serve([streams: #"{"results":[{"id":2,"name":"x","stream_id":77}]}"#,
               channels: #"{"results":[{"id":11,"uuid":"b","streams":[2]}]}"#, create: "{}"])
        try await recorder().record(channel(), minutes: 120)
        let sent = try XCTUnwrap(StubServer.requests.last { $0.call == create }).body
        XCTAssertNil((sent["custom_properties"] as? [String: Any])?["program"])
        let start = try XCTUnwrap(DispatcharrDates.parse(sent["start_time"] as? String))
        let end = try XCTUnwrap(DispatcharrDates.parse(sent["end_time"] as? String))
        XCTAssertEqual(end.timeIntervalSince(start), 7200, accuracy: 1)
    }

    func test_series_isOfferedOnlyWhenTheServersGuideHasIt() async throws {
        var answers = [streams: #"{"results":[{"id":2,"name":"x","stream_id":77}]}"#,
                       channels: #"{"results":[{"id":11,"uuid":"b","epg_data_id":4,"streams":[2]}]}"#,
                       "GET /api/epg/epgdata/4/": #"{"id":4,"tvg_id":"canal","epg_source":3}"#,
                       preview: #"{"matches":[{"title":"Le Film"}],"total":1}"#]
        serve(answers)
        let channel = channel()
        var options = try await recorder().recordOptions(for: program(on: channel), on: channel)
        XCTAssertEqual(options.map(\.payload), ["once", "all", "new"])
        answers[preview] = #"{"matches":[],"total":0}"#
        serve(answers)
        options = try await recorder().recordOptions(for: program(on: channel), on: channel)
        XCTAssertEqual(options.map(\.payload), ["once"])
        answers[preview] = nil
        serve(answers)
        options = try await recorder().recordOptions(for: program(on: channel), on: channel)
        XCTAssertEqual(options.map(\.payload), ["once"])
    }

    // MARK: Routing and what is said

    private func recordingJSON(id: Int = 1, from start: TimeInterval, to end: TimeInterval, extra: String) -> String {
        let format = { DispatcharrDates.format(Date().addingTimeInterval($0)) }
        return #"[{"id":\#(id),"channel":11,"start_time":"\#(format(start))","end_time":"\#(format(end))","custom_properties":{\#(extra)}}]"#
    }

    private func install(limit: Int? = 1) {
        store.setServerSource(recorder(), of: .dispatcharr)
        store.setServerSource(StubSubscription(limit: limit), of: .xtream)
    }

    func test_routing_andNoSourceOfChannels() {
        store.setServerSource(recorder(), of: .dispatcharr)
        XCTAssertFalse(store.hasConfiguredSources)
        XCTAssertTrue(store.hasRecordingSources)
        XCTAssertTrue(store.channelSources.isEmpty)
        let channel = channel()
        XCTAssertTrue(store.canRecord(program(on: channel), on: channel))
        XCTAssertTrue(store.canRecord(nil, on: channel))
        XCTAssertFalse(store.canRecord(program(on: channel, start: -7200), on: channel))
        XCTAssertTrue(store.recordsElsewhere(channel))
        let other = UnifiedChannel(id: "m3u:x:a", sourceType: .genericM3U, sourceId: "x", name: "A")
        XCTAssertFalse(store.canRecord(nil, on: other))
        store.setServerSource(recorder(showsChannels: true), of: .dispatcharr)
        XCTAssertFalse(store.canRecord(nil, on: channel))
    }

    func test_unreachable_keepsTheKnownRecordings_andSaysWhy() async {
        install()
        let channel = channel()
        serve([recordings: recordingJSON(from: 3600, to: 7200, extra: #""tribune_channel":"\#(channel.id)""#),
               "GET /api/channels/channels/11/streams/": #"[{"id":2,"name":"Canal","stream_id":77}]"#])
        await store.refreshScheduledRecordings()
        XCTAssertEqual(store.scheduledRecordings.map(\.title), ["Canal"])
        XCTAssertEqual(store.scheduledRecordings.first?.channelId, channel.id)
        XCTAssertNil(store.recordingsIssue)

        StubServer.error = URLError(.cannotConnectToHost)
        await store.refreshScheduledRecordings()
        XCTAssertEqual(store.scheduledRecordings.count, 1)
        XCTAssertEqual(store.recordingsIssue, DispatcharrDVRError.unreachable.localizedDescription)
        await assertThrows(.unreachable) { _ = try await self.store.recordOptions(for: self.program(on: channel), on: channel) }
    }

    // MARK: Finished recordings

    private func state(_ properties: String, end: TimeInterval = -60) throws -> LiveTVScheduledRecording.Finished? {
        let json = recordingJSON(from: end - 3600, to: end, extra: properties)
        let recording = try JSONDecoder().decode([DispatcharrRecording].self, from: Data(json.utf8))[0]
        return IPTVProvider.finished(recording, now: Date())
    }

    func test_finished_states() throws {
        XCTAssertEqual(try state(#""status":"completed","remux_success":true,"bytes_written":9"#)?.state, .ready)
        XCTAssertEqual(try state(#""status":"completed","remux_success":true,"bytes_written":9"#)?.bytes, 9)
        XCTAssertEqual(try state(#""status":"completed","remux_success":true"#)?.plannedLength ?? 0, 3600, accuracy: 1)
        XCTAssertEqual(try state(#""status":"stopped","remux_success":true"#)?.isCutShort, false)
        XCTAssertEqual(try state(#""status":"interrupted","remux_success":true"#)?.isCutShort, true)
        XCTAssertEqual(try state(#""status":"interrupted","remux_success":false"#)?.state, .failed)
        // Over, its file still being made, then put together, then never.
        XCTAssertEqual(try state(#""status":"stopped""#)?.state, .preparing)
        XCTAssertEqual(try state(#""status":"stopped","file_url":"/api/channels/recordings/1/hls/index.m3u8""#)?.state, .preparing)
        XCTAssertEqual(try state(#""status":"stopped","file_url":"/api/channels/recordings/1/file/""#)?.state, .ready)
        XCTAssertEqual(try state(#""status":"completed""#, end: -9000)?.state, .failed)
        let stopped = DispatcharrDates.format(Date().addingTimeInterval(-9000)).replacingOccurrences(of: "T", with: " ")
        XCTAssertEqual(try state(#""status":"stopped","stopped_at":"\#(stopped)""#, end: 600)?.state, .failed)
        // Never begun, to come, running.
        XCTAssertEqual(try state("")?.state, .failed)
        XCTAssertNil(try state("", end: 9000))
        XCTAssertNil(try state(#""status":"recording""#, end: 600))
    }

    /// The start of a file as the recorder's tool writes it, 170.023 s long.
    private var matroska: Data {
        func element(_ id: [UInt8], _ body: [UInt8]) -> [UInt8] { id + [0x80 | UInt8(body.count)] + body }
        let length = withUnsafeBytes(of: Double(170_023).bitPattern.bigEndian) { Array($0) }
        let info = element([0x15, 0x49, 0xA9, 0x66], element([0x2A, 0xD7, 0xB1], [0x0F, 0x42, 0x40]) + element([0x4D, 0x80], [65]) + element([0x44, 0x89], length))
        return Data(element([0x1A, 0x45, 0xDF, 0xA3], [0x42, 0x86, 0x81, 1])
            + [0x18, 0x53, 0x80, 0x67, 0x01, 0, 0, 0, 0x10, 0, 0, 0] + element([0xEC], [0, 0, 0]) + info + [0x16, 0x54, 0xAE, 0x6B, 0x45, 0])
    }

    func test_length_isReadFromTheFile() {
        XCTAssertEqual(MatroskaHeader.duration(in: matroska) ?? 0, 170.023, accuracy: 0.001)
        XCTAssertNil(MatroskaHeader.duration(in: Data("#EXTM3U".utf8)))
        for count in 0..<matroska.count - 6 { _ = MatroskaHeader.duration(in: matroska.prefix(count)) }
        for index in matroska.indices { var bad = matroska; bad[index] = 0xFF; _ = MatroskaHeader.duration(in: bad) }
        XCTAssertNil(MatroskaHeader.duration(in: matroska.prefix(40)))
    }

    func test_finished_areNewestFirst_andPlayWithTheKeyInAHeader() async throws {
        install()
        let channel = channel()
        let ready = #""status":"completed","remux_success":true,"tribune_channel":"\#(channel.id)""#
        let lists = [recordingJSON(id: 1, from: -9000, to: -5400, extra: ready), recordingJSON(id: 2, from: -5000, to: -1400, extra: ready),
                     recordingJSON(id: 3, from: 3600, to: 7200, extra: "")]
        serve([recordings: "[" + lists.map { $0.dropFirst().dropLast() }.joined(separator: ",") + "]",
               "GET /api/channels/channels/11/streams/": #"[{"id":2,"name":"Canal","stream_id":77}]"#,
               "GET /api/channels/recordings/2/file/": "file"])
        StubServer.file = matroska
        await store.refreshScheduledRecordings()
        XCTAssertEqual(store.finishedRecordings.map(\.id), ["2", "1"])
        XCTAssertEqual(store.scheduledRecordings.filter(\.isActive).map(\.id), ["3"])
        XCTAssertNil(store.activeRecording(for: nil, on: channel))
        XCTAssertFalse(SubscriptionLine.shared.isTaken)

        let file = await store.recordedFile("2", on: "dispatcharr:test")
        XCTAssertEqual(file?.url?.absoluteString, "http://mac.test:9191/api/channels/recordings/2/file/")
        XCTAssertEqual(file?.value(forHTTPHeaderField: "X-API-Key"), "key")
        let length = await store.recordedLength(of: store.finishedRecordings[0])
        XCTAssertEqual(length ?? 0, 170.023, accuracy: 0.001)
        XCTAssertEqual(StubServer.headers["Range"], "bytes=0-8191")
        XCTAssertEqual(StubServer.headers["X-API-Key"], "key")
        // Asked once.
        _ = await store.recordedLength(of: store.finishedRecordings[0])
        XCTAssertEqual(calls("GET /api/channels/recordings/2/file/"), 1)
    }

    func test_deletingAFinishedRecording_erasesItOnTheServer() async throws {
        install()
        serve([recordings: recordingJSON(from: -9000, to: -5400, extra: #""status":"completed","remux_success":true"#),
               "GET /api/channels/channels/11/streams/": "[]", "DELETE /api/channels/recordings/1/": "{}"])
        await store.refreshScheduledRecordings()
        try await store.cancel(try XCTUnwrap(store.finishedRecordings.first))
        XCTAssertEqual(calls("DELETE /api/channels/recordings/1/"), 1)
        XCTAssertEqual(calls("POST /api/channels/recordings/1/stop/"), 0)
    }

    func test_refusals_haveTheirOwnMessage() async {
        serve([:], status: [streams: 401])
        await assertThrows(.keyRefused) { try await self.recorder().record(self.channel(), minutes: 30) }
        serve([:], status: [streams: 403])
        await assertThrows(.notAllowed) { try await self.recorder().record(self.channel(), minutes: 30) }
    }

    func test_oneStream_warnsBeforeRecordingAndBeforeWatching() async {
        install()
        let channel = channel()
        let soon = program(on: channel), onAir = program(on: channel, start: -600)
        serve([recordings: "[]"])
        await store.refreshScheduledRecordings()
        let plain = await store.recordingNotice(for: soon, on: channel, isPlaying: true)
        let playing = await store.recordingNotice(for: onAir, on: channel, isPlaying: true)
        XCTAssertNotNil(plain)
        XCTAssertGreaterThan(playing?.count ?? 0, plain?.count ?? 0)
        let nothing = await store.recordingAtRisk(watching: channel)
        XCTAssertNil(nothing)

        serve([recordings: recordingJSON(id: 9, from: -600, to: 7200, extra: #""status":"recording","program":{"title":"Match"}"#),
               "GET /api/channels/channels/11/streams/": "[]"])
        await store.refreshScheduledRecordings()
        let overlapping = await store.recordingNotice(for: soon, on: channel, isPlaying: false)
        XCTAssertTrue(overlapping?.contains("Match") == true)

        var asked = 0
        var mayStart = await store.mayStart(channel) { _ in asked += 1; return false }
        XCTAssertFalse(mayStart)
        mayStart = await store.mayStart(channel) { _ in asked += 1; return true }
        XCTAssertTrue(mayStart)
        mayStart = await store.mayStart(channel) { _ in asked += 1; return false }
        XCTAssertTrue(mayStart, "asked once per recording")
        XCTAssertEqual(asked, 2)
        store.recordingsPutAtRisk = []
    }

    /// Someone else watches the subscription on another device.
    func test_aTakenLine_isSaidBeforeCuttingThem() async {
        let channel = channel(), subscription = StubSubscription(limit: 1, inUse: 1)
        store.setServerSource(subscription, of: .xtream)
        var asked: [LiveStartQuestion] = []
        let refused = await store.mayStart(channel) { asked.append($0); return false }
        XCTAssertFalse(refused)
        let insists = await store.mayStart(channel) { asked.append($0); return true }
        XCTAssertTrue(insists)
        XCTAssertEqual(asked.count, 2)
        XCTAssertTrue(asked[0].message.contains("IPTV"))

        for (open, limit) in [(0, 1), (1, 2), (nil, 1)] as [(Int?, Int)] {
            store.setServerSource(StubSubscription(limit: limit, inUse: open), of: .xtream)
            let starts = await store.mayStart(channel) { asked.append($0); return false }
            XCTAssertTrue(starts, "free, or nothing said")
        }
        // Changing channel here: what the panel counts is this device's own.
        store.setServerSource(subscription, of: .xtream)
        store.beganWatching(channel).cancel()
        let zaps = await store.mayStart(channel) { asked.append($0); return false }
        XCTAssertTrue(zaps)
        XCTAssertEqual(asked.count, 2)
    }

    func test_severalStreams_warnOfNothing() async {
        install(limit: 3)
        serve([recordings: recordingJSON(from: -600, to: 7200, extra: #""status":"recording""#),
               "GET /api/channels/channels/11/streams/": "[]"])
        await store.refreshScheduledRecordings()
        let channel = channel()
        let notice = await store.recordingNotice(for: program(on: channel), on: channel, isPlaying: true)
        let atRisk = await store.recordingAtRisk(watching: channel)
        XCTAssertNil(notice)
        XCTAssertNil(atRisk)
    }
}
