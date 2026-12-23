// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// OpenSubtitles' fingerprint of a video file: its size plus the sums of its first and last 64 KB.
nonisolated enum MovieHash {
    static let chunk = 65_536

    static func hash(size: Int64, head: Data, tail: Data) -> String? {
        guard size >= Int64(chunk) * 2, head.count == chunk, tail.count == chunk else { return nil }
        let sum = [head, tail].reduce(UInt64(size)) { sum, data in
            data.withUnsafeBytes { bytes in
                stride(from: 0, to: chunk, by: 8).reduce(sum) {
                    $0 &+ UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: $1, as: UInt64.self))
                }
            }
        }
        let hex = String(sum, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }

    /// Reads the two ends of the original file, on this device or on the server. Nil when it can't: the search goes on without.
    static func of(_ request: PlexPlaybackRequest) async -> String? {
        guard !request.isStacked, let url = await originalFile(of: request) else { return nil }
        if url.isFileURL { return local(url) }
        // Reading the file again would cut the picture on an account that plays one stream at a time.
        if request.providerPlayback?.provider.opensOneStream == true { return nil }
        return await remote(url, headers: request.headers)
    }

    @MainActor
    private static func originalFile(of request: PlexPlaybackRequest) -> URL? {
        if request.isLocal { return request.url }
        if let playback = request.providerPlayback {
            return request.plan == .original ? request.url : playback.quality.probeURL
        }
        return request.item.Media?.first?.Part?.first?.key.flatMap {
            PlexSession.directPlayURL(serverURL: request.serverURL, token: request.token, partKey: $0)
        }
    }

    static func local(_ url: URL) -> String? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let size = try? file.seekToEnd(), size >= UInt64(chunk) * 2,
              (try? file.seek(toOffset: 0)) != nil, let head = try? file.read(upToCount: chunk),
              (try? file.seek(toOffset: size - UInt64(chunk))) != nil, let tail = try? file.read(upToCount: chunk) else { return nil }
        return hash(size: Int64(size), head: head, tail: tail)
    }

    private static func remote(_ url: URL, headers: [String: String]) async -> String? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 8
        // The delegate accepts a Plex server reached by its address, as every other request to it does.
        let session = URLSession(configuration: configuration, delegate: PlexCertificateDelegate(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        func read(_ from: Int64) async -> (data: Data, size: Int64)? {
            var request = URLRequest(url: url)
            headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
            request.setValue("bytes=\(from)-\(from + Int64(chunk) - 1)", forHTTPHeaderField: "Range")
            // Bytes rather than data: a server that ignores the range would send the whole movie.
            guard let (bytes, response) = try? await session.bytes(for: request),
                  let http = response as? HTTPURLResponse, http.statusCode == 206,
                  let size = http.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap({ Int64($0) })
            else { return nil }
            var data = Data(capacity: chunk)
            do { for try await byte in bytes.prefix(chunk) { data.append(byte) } } catch { return nil }
            return (data, size)
        }
        guard let head = await read(0), head.size >= Int64(chunk) * 2,
              let tail = await read(head.size - Int64(chunk)) else { return nil }
        return hash(size: head.size, head: head.data, tail: tail.data)
    }
}
