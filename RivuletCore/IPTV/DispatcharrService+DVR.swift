// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

//
//  DispatcharrService+DVR.swift
//  Rivulet
//
//  Dispatcharr's REST API for recording: channels (to find the API's id for
//  a playlist channel), one-off recordings, series rules and recurring rules.
//  Every call needs the API key; the playlist and guide do not.
//
//  Shapes follow Dispatcharr 0.31 (apps/channels/api_views.py and the web
//  guide's own calls in frontend/src/api.js).
//

import Foundation

// MARK: - API models

/// A channel as `/api/channels/channels/summary/` lists it: enough to tie a
/// playlist channel (whose stream URL ends in the channel's uuid) to the
/// API's integer id and its guide entry.
nonisolated struct DispatcharrChannelSummary: Decodable, Sendable {
    let id: Int
    let uuid: String
    let name: String?
    let channelNumber: Double?
    let epgDataId: Int?
    /// The ids of its streams. The summary list leaves them out.
    var streams: [Int]?

    enum CodingKeys: String, CodingKey {
        case id, uuid, name, streams
        case channelNumber = "channel_number"
        case epgDataId = "epg_data_id"
    }
}

/// A channel of a provider as Dispatcharr keeps it, before it is one of Dispatcharr's own channels.
nonisolated struct DispatcharrSourceStream: Decodable, Sendable {
    let id: Int
    let name: String?
    /// The provider's own id for it.
    let providerId: Int?
    let isStale: Bool

    init(id: Int, name: String?, providerId: Int?, isStale: Bool = false) {
        self.id = id
        self.name = name
        self.providerId = providerId
        self.isStale = isStale
    }

    enum CodingKeys: String, CodingKey {
        case id, name, url
        case providerId = "stream_id"
        case isStale = "is_stale"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        isStale = (try? c.decodeIfPresent(Bool.self, forKey: .isStale)) ?? false
        // A plain playlist leaves the id out. Its address ends in it but also holds the login, so it is not kept.
        providerId = DispatcharrLenient.int(c, .providerId)
            ?? (try? c.decodeIfPresent(String.self, forKey: .url)).flatMap { URL(string: $0) }.flatMap(XtreamService.streamId(in:))
    }

    /// The stream with the provider's `id`: one still in its playlist first, then one of the same name.
    static func best(_ streams: [Self], id: Int, name: String) -> Self? {
        let matches = streams.filter { $0.providerId == id }
        return matches.first { !$0.isStale && $0.name == name } ?? matches.first { !$0.isStale } ?? matches.first
    }
}

nonisolated struct DispatcharrPage<Item: Decodable & Sendable>: Decodable, Sendable {
    let results: [Item]
}

/// The guide entry a channel is mapped to. Series rules match on its
/// `tvg_id`, which is the EPG source's own id for the channel, not the
/// playlist's (that is the channel number unless configured otherwise).
nonisolated struct DispatcharrEPGData: Decodable, Sendable {
    let id: Int
    let tvgId: String?
    let epgSource: Int?

    enum CodingKeys: String, CodingKey {
        case id
        case tvgId = "tvg_id"
        case epgSource = "epg_source"
    }
}

nonisolated struct DispatcharrRecording: Decodable, Sendable {
    let id: Int
    let channel: Int
    let startTime: Date
    let endTime: Date
    let properties: Properties

    /// The subset of `custom_properties` the app reads. The DVR writes many
    /// more keys; each one here decodes on its own so an odd value in one
    /// never drops the recording.
    nonisolated struct Properties: Decodable, Sendable {
        var status: String?
        var program: Program?
        var rule: RuleRef?
        var posterURL: String?
        var posterLogoId: Int?
        /// The channel of another source this was asked for on. The app's own key, which the server hands back.
        var requestedChannel: String?
        /// Whether the file was put together. Nil until the server has tried, a little after the end.
        var isAssembled: Bool?
        /// Where the server would play it from: the finished file, or the pieces of one still being made.
        var fileURL: String?
        var bytes: Int?
        var stoppedAt: Date?

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            status = try? c.decodeIfPresent(String.self, forKey: .status)
            program = try? c.decodeIfPresent(Program.self, forKey: .program)
            rule = try? c.decodeIfPresent(RuleRef.self, forKey: .rule)
            posterURL = try? c.decodeIfPresent(String.self, forKey: .posterURL)
            posterLogoId = try? c.decodeIfPresent(Int.self, forKey: .posterLogoId)
            requestedChannel = try? c.decodeIfPresent(String.self, forKey: .requestedChannel)
            isAssembled = try? c.decodeIfPresent(Bool.self, forKey: .isAssembled)
            fileURL = try? c.decodeIfPresent(String.self, forKey: .fileURL)
            bytes = DispatcharrLenient.int(c, .bytes)
            stoppedAt = DispatcharrDates.parse((try? c.decodeIfPresent(String.self, forKey: .stoppedAt))?
                .replacingOccurrences(of: " ", with: "T"))
        }

        enum CodingKeys: String, CodingKey {
            case status, program, rule
            case posterURL = "poster_url"
            case posterLogoId = "poster_logo_id"
            case requestedChannel = "tribune_channel"
            case isAssembled = "remux_success"
            case fileURL = "file_url"
            case bytes = "bytes_written"
            case stoppedAt = "stopped_at"
        }
    }

    /// The guide programme the recording was made from, as the DVR copied it.
    nonisolated struct Program: Decodable, Sendable {
        var title: String?
        var subtitle: String?
        var description: String?
        var startTime: String?
        var endTime: String?
        var tvgId: String?
        var epgSourceId: Int?

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = try? c.decodeIfPresent(String.self, forKey: .title)
            subtitle = try? c.decodeIfPresent(String.self, forKey: .subtitle)
            description = try? c.decodeIfPresent(String.self, forKey: .description)
            startTime = try? c.decodeIfPresent(String.self, forKey: .startTime)
            endTime = try? c.decodeIfPresent(String.self, forKey: .endTime)
            tvgId = try? c.decodeIfPresent(String.self, forKey: .tvgId)
            epgSourceId = DispatcharrLenient.int(c, .epgSourceId)
        }

        enum CodingKeys: String, CodingKey {
            case title, description
            case subtitle = "sub_title"
            case startTime = "start_time"
            case endTime = "end_time"
            case tvgId = "tvg_id"
            case epgSourceId = "epg_source_id"
        }
    }

    /// Set on recordings a recurring rule made.
    nonisolated struct RuleRef: Decodable, Sendable {
        var type: String?
        var id: Int?
        var name: String?
    }

    enum CodingKeys: String, CodingKey {
        case id, channel
        case startTime = "start_time"
        case endTime = "end_time"
        case properties = "custom_properties"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        channel = try c.decode(Int.self, forKey: .channel)
        guard let start = DispatcharrDates.parse(try c.decode(String.self, forKey: .startTime)),
              let end = DispatcharrDates.parse(try c.decode(String.self, forKey: .endTime)) else {
            throw DecodingError.dataCorruptedError(forKey: .startTime, in: c,
                                                   debugDescription: "Unreadable recording time")
        }
        startTime = start
        endTime = end
        properties = (try? c.decodeIfPresent(Properties.self, forKey: .properties)) ?? Properties()
    }
}

/// A series rule. Dispatcharr keeps these in settings rather than a table,
/// so they have no id: a rule is its (tvg_id, title, source).
nonisolated struct DispatcharrSeriesRule: Codable, Sendable, Hashable {
    var tvgId: String?
    var title: String?
    var mode: String?
    var epgSourceId: Int?

    enum CodingKeys: String, CodingKey {
        case title, mode
        case tvgId = "tvg_id"
        case epgSourceId = "epg_source_id"
    }

    init(tvgId: String?, title: String?, mode: String?, epgSourceId: Int?) {
        self.tvgId = tvgId
        self.title = title
        self.mode = mode
        self.epgSourceId = epgSourceId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tvgId = try? c.decodeIfPresent(String.self, forKey: .tvgId)
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        mode = try? c.decodeIfPresent(String.self, forKey: .mode)
        epgSourceId = DispatcharrLenient.int(c, .epgSourceId)
    }

    /// Whether this rule is the one behind a recording of `program`: same
    /// guide channel, and the same title unless the rule matches any title.
    func covers(_ program: DispatcharrRecording.Program) -> Bool {
        guard (tvgId ?? "") == (program.tvgId ?? "") else { return false }
        if let title, !title.isEmpty, title != program.title { return false }
        if let epgSourceId, let other = program.epgSourceId, epgSourceId != other { return false }
        return true
    }
}

/// `GET /api/channels/series-rules/` wraps the list.
nonisolated struct DispatcharrSeriesRuleList: Decodable, Sendable {
    let rules: [DispatcharrSeriesRule]
}

nonisolated struct DispatcharrRecurringRule: Decodable, Sendable {
    let id: Int
    let channel: Int
    let daysOfWeek: [Int]
    let startTime: String
    let endTime: String
    let enabled: Bool
    let name: String?

    enum CodingKeys: String, CodingKey {
        case id, channel, enabled, name
        case daysOfWeek = "days_of_week"
        case startTime = "start_time"
        case endTime = "end_time"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        channel = try c.decode(Int.self, forKey: .channel)
        daysOfWeek = (try? c.decodeIfPresent([Int].self, forKey: .daysOfWeek)) ?? []
        startTime = (try? c.decodeIfPresent(String.self, forKey: .startTime)) ?? ""
        endTime = (try? c.decodeIfPresent(String.self, forKey: .endTime)) ?? ""
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
        name = try? c.decodeIfPresent(String.self, forKey: .name)
    }
}

// MARK: - Decoding helpers

nonisolated enum DispatcharrDates {
    /// Django writes ISO 8601 with an offset, with or without fractional
    /// seconds ("2026-07-09T14:00:00Z", "2026-07-09T14:00:00.123456+00:00").
    static func parse(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: string)
    }

    static func format(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}

nonisolated enum DispatcharrLenient {
    /// An integer the server may store as a number or a numeric string.
    static func int<K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K) -> Int? {
        if let value = try? container.decodeIfPresent(Int.self, forKey: key) { return value }
        if let text = try? container.decodeIfPresent(String.self, forKey: key) { return Int(text) }
        return nil
    }
}

// MARK: - Calls

extension DispatcharrService {

    func fetchChannelSummaries() async throws -> [DispatcharrChannelSummary] {
        try await getJSON("api/channels/channels/summary/", timeout: Self.longTimeout)
    }

    /// Provider streams whose `field` contains `value`.
    func findStreams(by field: String, _ value: String) async throws -> [DispatcharrSourceStream] {
        let page: DispatcharrPage<DispatcharrSourceStream> = try await getJSON(
            "api/channels/streams/", query: [URLQueryItem(name: field, value: value), Self.pageSize])
        return page.results
    }

    func fetchStreams(ofChannel id: Int) async throws -> [DispatcharrSourceStream] {
        try await getJSON("api/channels/channels/\(id)/streams/")
    }

    func findChannels(named name: String) async throws -> [DispatcharrChannelSummary] {
        let page: DispatcharrPage<DispatcharrChannelSummary> = try await getJSON(
            "api/channels/channels/",
            query: [URLQueryItem(name: "name", value: name), URLQueryItem(name: "visibility_filter", value: "all"),
                    URLQueryItem(name: "page", value: "1"), Self.pageSize])
        return page.results
    }

    /// Makes a channel of a provider's stream, numbered after the last one and in no profile.
    func createChannel(fromStream id: Int) async throws -> DispatcharrChannelSummary {
        do {
            let data = try await send("api/channels/channels/from-stream/", method: "POST",
                                      json: ["stream_id": id, "channel_number": -1, "channel_profile_ids": [Int]()])
            return try JSONDecoder().decode(DispatcharrChannelSummary.self, from: data)
        } catch DispatcharrDVRError.notAllowed {
            throw DispatcharrDVRError.needsAdministrator
        }
    }

    func fetchEPGData(id: Int) async throws -> DispatcharrEPGData {
        try await getJSON("api/epg/epgdata/\(id)/")
    }

    /// A small answer that needs the key and the right to see recordings.
    func checkRecording() async throws {
        _ = try await send("api/channels/recordings/", method: "GET",
                           query: [URLQueryItem(name: "for_guide", value: "true")])
    }

    func fetchRecordings() async throws -> [DispatcharrRecording] {
        try await getJSON("api/channels/recordings/")
    }

    /// Record one airing. The programme goes along so the server applies its
    /// own padding and names the file from the guide, as the web guide does.
    /// Without one it records the channel for that time.
    func createRecording(channelId: Int, start: Date, end: Date,
                         program: [String: String]?, requestedChannel: String? = nil) async throws {
        var properties: [String: Any] = [:]
        if let program { properties["program"] = program }
        if let requestedChannel { properties["tribune_channel"] = requestedChannel }
        let body: [String: Any] = [
            "channel": "\(channelId)",
            "start_time": DispatcharrDates.format(start),
            "end_time": DispatcharrDates.format(end),
            "custom_properties": properties,
        ]
        _ = try await send("api/channels/recordings/", method: "POST", json: body)
    }

    func deleteRecording(id: Int) async throws {
        _ = try await send("api/channels/recordings/\(id)/", method: "DELETE")
    }

    /// The finished file, a Matroska one read in any order. The key is in a header, never in the address.
    func recordingFile(id: Int) -> URLRequest {
        authenticatedRequest(for: baseURL.appendingPathComponent("api/channels/recordings/\(id)/file", isDirectory: true))
    }

    /// How long a finished recording plays, read from the start of its file: the server doesn't say.
    func recordingLength(id: Int) async throws -> TimeInterval? {
        var request = recordingFile(id: id)
        request.timeoutInterval = Self.timeout
        request.setValue("bytes=0-\(MatroskaHeader.headLength - 1)", forHTTPHeaderField: "Range")
        let (bytes, response) = try await session.bytes(for: request)
        // A server that sends the whole file is cut there.
        defer { bytes.task.cancel() }
        try validateResponse(response)
        return MatroskaHeader.duration(in: try await bytes.prefix(MatroskaHeader.headLength).reduce(into: [UInt8]()) { $0.append($1) })
    }

    /// End a recording in progress, keeping what has been recorded.
    func stopRecording(id: Int) async throws {
        _ = try await send("api/channels/recordings/\(id)/stop/", method: "POST")
    }

    func fetchSeriesRules() async throws -> [DispatcharrSeriesRule] {
        let envelope: DispatcharrSeriesRuleList = try await getJSON("api/channels/series-rules/")
        return envelope.rules
    }

    /// Whether a series rule would find anything in the server's own guide.
    func seriesRuleMatches(tvgId: String, title: String, mode: String, epgSourceId: Int?) async throws -> Bool {
        nonisolated struct Preview: Decodable { let matches: [Match] }
        nonisolated struct Match: Decodable {}
        var body: [String: Any] = ["tvg_id": tvgId, "title": title, "mode": mode, "limit": 1]
        if let epgSourceId { body["epg_source_id"] = epgSourceId }
        let data = try await send("api/channels/series-rules/preview/", method: "POST", json: body)
        return try !JSONDecoder().decode(Preview.self, from: data).matches.isEmpty
    }

    /// Save a series rule and have the server schedule what it matches now.
    /// The web guide makes the same two calls, in this order.
    func createSeriesRule(tvgId: String, title: String, mode: String,
                          epgSourceId: Int?, channelId: Int?) async throws {
        var body: [String: Any] = ["tvg_id": tvgId, "title": title, "mode": mode]
        if let epgSourceId { body["epg_source_id"] = epgSourceId }
        if let channelId { body["channel_id"] = channelId }
        _ = try await send("api/channels/series-rules/", method: "POST", json: body)
        _ = try await send("api/channels/series-rules/evaluate/", method: "POST", json: ["tvg_id": tvgId],
                           timeout: Self.longTimeout)
    }

    /// Remove a series rule. The server also drops the future recordings it
    /// made.
    func deleteSeriesRule(_ rule: DispatcharrSeriesRule) async throws {
        var query = [URLQueryItem(name: "tvg_id", value: rule.tvgId ?? "")]
        if let title = rule.title { query.append(URLQueryItem(name: "title", value: title)) }
        if let source = rule.epgSourceId { query.append(URLQueryItem(name: "epg_source_id", value: String(source))) }
        _ = try await send("api/channels/series-rules/", method: "DELETE", query: query)
    }

    func fetchRecurringRules() async throws -> [DispatcharrRecurringRule] {
        try await getJSON("api/channels/recurring-rules/")
    }

    func deleteRecurringRule(id: Int) async throws {
        _ = try await send("api/channels/recurring-rules/\(id)/", method: "DELETE")
    }

    // MARK: Plumbing

    /// The server is on the home network: one that says nothing for this long is off or asleep.
    private static let timeout: TimeInterval = 8
    /// For the calls it works on before it answers.
    private static let longTimeout: TimeInterval = 60
    private static let pageSize = URLQueryItem(name: "page_size", value: "1000")

    private func getJSON<T: Decodable>(_ path: String, query: [URLQueryItem] = [],
                                       timeout: TimeInterval = timeout) async throws -> T {
        let data = try await send(path, method: "GET", query: query, timeout: timeout)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func send(_ path: String, method: String, query: [URLQueryItem] = [],
                      json: [String: Any]? = nil, timeout: TimeInterval = timeout) async throws -> Data {
        guard apiToken?.isEmpty == false else { throw DispatcharrError.unauthorized }
        var url = baseURL.appendingPathComponent(path)
        // appendingPathComponent drops a trailing slash; Django routes want it.
        if path.hasSuffix("/"), !url.absoluteString.hasSuffix("/") {
            url = URL(string: url.absoluteString + "/") ?? url
        }
        if !query.isEmpty, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.queryItems = query
            // Left as it is, the server reads the plus of "Canal+" as a space.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            url = components.url ?? url
        }
        var request = authenticatedRequest(for: url, method: method)
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let json {
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code != .cancelled {
            throw DispatcharrDVRError.unreachable
        }
        switch (response as? HTTPURLResponse)?.statusCode {
        case 401: throw DispatcharrDVRError.keyRefused
        case 403: throw DispatcharrDVRError.notAllowed
        // Its container answers before it has started.
        case 502, 503, 504: throw DispatcharrDVRError.unreachable
        default: try validateResponse(response)
        }
        return data
    }
}
