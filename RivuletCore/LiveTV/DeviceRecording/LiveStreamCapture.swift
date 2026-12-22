// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Copies a live channel to a file, as sent: nothing is decoded, so it costs little power.
/// Takes a plain transport stream or an HLS playlist, and reconnects after a drop.
nonisolated struct LiveStreamCapture: Sendable {
    enum Failure: LocalizedError {
        case refused(Int)
        case encrypted
        case notVideo

        var errorDescription: String? {
            switch self {
            case .refused(let status): String(localized: "The channel refused the connection (error \(status)).")
            case .encrypted: String(localized: "This channel is encrypted and can't be recorded.")
            case .notVideo: String(localized: "The channel's archive didn't return a video.")
            }
        }
    }

    let url: URL
    let headers: [String: String]
    var session = URLSession(configuration: .ephemeral)

    private static let retryDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(5), .seconds(10), .seconds(20)]

    /// Appends to `file` until `end`, telling `progress` its size every few megabytes. Throws the last
    /// error when nothing could be recorded; a drop after that only leaves a gap.
    func record(to file: URL, until end: Date, progress: @escaping @Sendable (Int64) -> Void) async throws {
        guard FileManager.default.createFile(atPath: file.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let output = Output(handle: try FileHandle(forWritingTo: file), progress: progress)
        defer { output.close() }
        var failures = 0
        while Date() < end {
            try Task.checkCancellation()
            let before = output.bytes
            do {
                try await connect(to: output, until: end)
            } catch let failure as Failure where output.bytes == 0 && failures >= Self.retryDelays.count {
                throw failure
            } catch Failure.encrypted {
                throw Failure.encrypted
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as CocoaError {
                // The disk, not the channel: trying again will not help.
                throw error
            } catch {
                if output.bytes == 0, failures >= Self.retryDelays.count { throw error }
            }
            // A connection that brought something starts the waits over.
            failures = output.bytes > before ? 0 : failures + 1
            let delay = Self.retryDelays[min(failures, Self.retryDelays.count - 1)]
            if Date() < end { try await Task.sleep(for: delay) }
        }
    }

    // MARK: Connecting

    private func connect(to output: Output, until end: Date) async throws {
        let stream = HTTPStream(request(url), session: session)
        var isFirst = true
        for try await chunk in stream.chunks() {
            if isFirst, chunk.starts(with: Data("#EXTM3U".utf8)) {
                stream.cancel()
                return try await followPlaylist(url, output, until: end)
            }
            isFirst = false
            try output.write(chunk)
            if Date() >= end { return stream.cancel() }
        }
    }

    private func followPlaylist(_ address: URL, _ output: Output, until end: Date) async throws {
        var last: Int?
        var wroteInitialization = false
        while Date() < end {
            let (data, base) = try await fetch(address)
            switch HLSPlaylist(String(decoding: data, as: UTF8.self), at: base) {
            case nil:
                throw URLError(.cannotParseResponse)
            case .master(let streams):
                guard let best = streams.first else { throw URLError(.cannotParseResponse) }
                return try await followPlaylist(best, output, until: end)
            case .media(let media):
                guard !media.isEncrypted else { throw Failure.encrypted }
                if !wroteInitialization, let initialization = media.initialization {
                    try output.write(try await fetch(initialization).data)
                    wroteInitialization = true
                }
                // A restarted encoder counts from the beginning again.
                if let newest = media.segments.last?.sequence, let seen = last, newest < seen { last = nil }
                // A playlist also lists the last minutes: join near its end, where live is.
                let fresh = last.map { seen in media.segments.filter { $0.sequence > seen } } ?? media.segments.suffix(3)
                for segment in fresh {
                    try output.write(try await fetch(segment.url).data)
                    last = segment.sequence
                    if Date() >= end { return }
                }
                if media.hasEnded { return }
                try await Task.sleep(for: .seconds(max(1, media.targetDuration / 2)))
            }
        }
    }

    private func fetch(_ url: URL) async throws -> (data: Data, url: URL) {
        let (data, response) = try await session.data(for: request(url))
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) { throw Failure.refused(status) }
        return (data, response.url ?? url)
    }

    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 20)
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        return request
    }
}

/// The file being written. Used by one capture task at a time.
private nonisolated final class Output: @unchecked Sendable {
    private static let reportStep: Int64 = 2_000_000

    private(set) var bytes: Int64 = 0
    private var reported: Int64 = 0
    private let handle: FileHandle
    private let progress: @Sendable (Int64) -> Void

    init(handle: FileHandle, progress: @escaping @Sendable (Int64) -> Void) {
        self.handle = handle
        self.progress = progress
    }

    func write(_ data: Data) throws {
        try handle.write(contentsOf: data)
        bytes += Int64(data.count)
        guard bytes - reported >= Self.reportStep else { return }
        reported = bytes
        progress(bytes)
    }

    func close() { try? handle.close() }
}

/// A response body in the pieces it arrives in: `URLSession.bytes` hands out single bytes,
/// too slow for a video stream.
private nonisolated final class HTTPStream: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let task: URLSessionDataTask
    private var continuation: AsyncThrowingStream<Data, Error>.Continuation?

    init(_ request: URLRequest, session: URLSession) {
        task = session.dataTask(with: request)
        super.init()
    }

    func chunks() -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            self.continuation = continuation
            continuation.onTermination = { [task] _ in task.cancel() }
            task.delegate = self
            task.resume()
        }
    }

    func cancel() { task.cancel() }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            continuation?.finish(throwing: LiveStreamCapture.Failure.refused(status))
            completionHandler(.cancel)
        } else {
            completionHandler(.allow)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        continuation?.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        continuation?.finish(throwing: error)
    }
}
