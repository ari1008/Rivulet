// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// How the iOS and Mac artwork loaders ask for an image.
nonisolated enum ArtworkRequest {
    /// The Plex token rides a header, so the URL URLCache writes to disk never holds it.
    static func request(for url: URL) -> URLRequest {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              var items = parts.percentEncodedQueryItems,
              let index = items.firstIndex(where: { $0.name == "X-Plex-Token" }) else {
            return cached(URLRequest(url: url))
        }
        let token = items.remove(at: index).value?.removingPercentEncoding
        parts.percentEncodedQueryItems = items.isEmpty ? nil : items
        var request = URLRequest(url: parts.url ?? url)
        if let token { request.setValue(token, forHTTPHeaderField: "X-Plex-Token") }
        return cached(request)
    }

    /// A server names each version of a picture in its address (Jellyfin's and Emby's `tag`, the time in a Plex path), so
    /// the copy on the device is never out of date: it shows at once, and with the server down.
    private static func cached(_ request: URLRequest) -> URLRequest {
        var request = request
        if let url = request.url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
           parts.path.hasSuffix("/photo/:/transcode") || parts.queryItems?.contains(where: { $0.name.lowercased() == "tag" }) == true {
            request.cachePolicy = .returnCacheDataElseLoad
        }
        return request
    }

    /// The picture's bytes. A refusal is not kept, so it never stands for the picture.
    static func data(for url: URL, session: URLSession) async throws -> (Data, URLResponse) {
        let request = request(for: url)
        let answer = try await session.data(for: request)
        if ((answer.1 as? HTTPURLResponse)?.statusCode ?? 200) >= 400 {
            session.configuration.urlCache?.removeCachedResponse(for: request)
        }
        return answer
    }

    /// A small memory tier (the loaders hold decoded images) and a real disk tier.
    static func makeCache() -> URLCache {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ArtworkURLCache", isDirectory: true)
        return URLCache(memoryCapacity: 8 * 1024 * 1024, diskCapacity: 256 * 1024 * 1024, directory: dir)
    }
}
