// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Hands a live channel to the TV through this device. A provider's stream has no playlist, or lacks the
/// permission the TV's player asks for, and may want headers the TV can't send; this device adds all three.
/// It has to stay awake for as long as the channel plays.
actor CastRelay {
    /// Segments kept for a TV that is a little late.
    private static let kept = 10
    private static let startLimit: TimeInterval = 25
    private static let reopenLimit = 5
    private static let playlistType = "application/vnd.apple.mpegurl"

    private let source: URL
    private let headers: [String: String]
    /// In every address, so that nothing else on the network can read the channel.
    private let secret = UUID().uuidString.lowercased()
    private let session = URLSession(configuration: .ephemeral, delegate: PlexCertificateDelegate(), delegateQueue: nil)
    private var server: CastHTTPServer?
    private var reading: Task<Void, Never>?
    private var segmenter = TSSegmenter()
    private var segments: [TSSegmenter.Segment] = []
    /// The provider sends a playlist of its own, found here after redirects.
    private var playlistURL: URL?
    private var failure: CastError?

    init(source: URL, headers: [String: String]) {
        self.source = source
        self.headers = headers
    }

    /// Opens the channel and returns the address to give the TV, once there is something to play.
    /// `address` is this device's, as the TV sees it.
    func start(address: String) async throws -> URL {
        let server = try CastHTTPServer { [weak self] path in await self?.respond(to: path) ?? .notFound }
        self.server = server
        let port = try await server.start()
        reading = Task { await self.read() }
        let deadline = Date().addingTimeInterval(Self.startLimit)
        while playlistURL == nil, segments.count < 2 {
            if let failure { throw failure }
            guard Date() < deadline else { throw CastError.cannotPlay }
            try await Task.sleep(for: .milliseconds(200))
        }
        guard let url = URL(string: "http://\(address):\(port)/\(secret)/index.m3u8") else { throw CastError.cannotPlay }
        return url
    }

    func stop() {
        reading?.cancel()
        server?.stop()
        server = nil
        segments = []
        session.invalidateAndCancel()
    }

    // MARK: - From the provider

    /// Follows the channel, opening it again when it drops.
    private func read() async {
        var attempts = 0
        while !Task.isCancelled, attempts < Self.reopenLimit {
            let before = segments.last?.number
            do {
                if try await readOnce() { return }
            } catch let error as CastError {
                failure = error
                return
            } catch {
                guard !Task.isCancelled else { return }
            }
            attempts = segments.last?.number == before ? attempts + 1 : 0
            segmenter.restart()
            try? await Task.sleep(for: .seconds(2))
        }
        failure = .cannotPlay
    }

    /// True when the provider answered with a playlist, which is then fetched each time the TV asks.
    private func readOnce() async throws -> Bool {
        let (bytes, response) = try await session.bytes(for: request(source))
        guard Self.isSuccess(response) else { throw URLError(.badServerResponse) }
        var chunk = Data()
        chunk.reserveCapacity(Self.chunkSize)
        var isFirst = true
        for try await byte in bytes {
            chunk.append(byte)
            if isFirst, chunk.count == Self.playlistMark.count {
                isFirst = false
                if chunk == Self.playlistMark {
                    playlistURL = response.url ?? source
                    return true
                }
            }
            guard chunk.count >= Self.chunkSize else { continue }
            try add(segmenter.append(chunk))
            chunk.removeAll(keepingCapacity: true)
        }
        return false
    }

    private static let playlistMark = Data("#EXTM3U".utf8)
    private static let chunkSize = 188 * 174

    private func add(_ new: [TSSegmenter.Segment]) throws {
        if segmenter.isUnsupportedVideo { throw CastError.unsupportedVideo }
        segments = (segments + new).suffix(Self.kept)
    }

    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 20)
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        return request
    }

    private static func isSuccess(_ response: URLResponse) -> Bool {
        (response as? HTTPURLResponse).map { 200..<300 ~= $0.statusCode } ?? false
    }

    // MARK: - To the TV

    private func respond(to path: String) async -> CastHTTPServer.Response {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard parts.count == 2, parts[0] == secret else { return .notFound }
        let name = parts[1]
        if name == "index.m3u8" {
            if let playlistURL { return await fetch(playlistURL) }
            return .init(contentType: Self.playlistType, body: Data(CastPlaylist.live(segments).utf8))
        }
        if let segment = segments.first(where: { "segment-\($0.number).ts" == name }) {
            return .init(contentType: "video/mp2t", body: segment.data)
        }
        if let url = Self.address(from: name) { return await fetch(url) }
        return .notFound
    }

    /// A file of the provider's own playlist, or a playlist inside it.
    private func fetch(_ url: URL) async -> CastHTTPServer.Response {
        guard let (data, response) = try? await session.data(for: request(url)), Self.isSuccess(response) else { return .badGateway }
        guard data.starts(with: Self.playlistMark) else {
            return .init(contentType: response.mimeType ?? "video/mp2t", body: data)
        }
        let text = CastPlaylist.rewriting(String(decoding: data, as: UTF8.self), from: response.url ?? url, relay: Self.name)
        return .init(contentType: Self.playlistType, body: Data(text.utf8))
    }

    /// The provider's address as a file name here, and back.
    static func name(for url: URL) -> String {
        let code = Data(url.absoluteString.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return "relay-\(code)"
    }

    static func address(from name: String) -> URL? {
        guard name.hasPrefix("relay-") else { return nil }
        var code = name.dropFirst(6).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        code += String(repeating: "=", count: (4 - code.count % 4) % 4)
        guard let url = Data(base64Encoded: code).flatMap({ URL(string: String(decoding: $0, as: UTF8.self)) }),
              ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
        return url
    }
}
