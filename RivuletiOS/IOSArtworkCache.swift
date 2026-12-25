// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation
import ImageIO
import UIKit

/// Memory cache for every piece of iOS artwork. Plex's transcode URLs carry
/// their requested size, so URL identity is also decode-size identity.
actor IOSArtworkCache {
    static let shared = IOSArtworkCache()

    /// NSCache is thread-safe; read synchronously so a recreated tile shows
    /// its art on the first frame instead of flashing a placeholder.
    nonisolated(unsafe) private let images = NSCache<NSURL, UIImage>()
    /// One shared fetch per URL, cancelled once every caller waiting on it is cancelled.
    private struct Download {
        let id: UUID
        let task: Task<UIImage?, Never>
        var waiters: Int
    }
    private var downloads: [URL: Download] = [:]
    /// Trusts the self-signed certificates a raw-IP or plex.direct server presents, as the API client does.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = ArtworkRequest.makeCache()
        return URLSession(configuration: config, delegate: PlexCertificateDelegate(), delegateQueue: nil)
    }()

    private init() {
        images.countLimit = 400
        images.totalCostLimit = 160 * 1024 * 1024
        // They come back from disk: better a tile that fades in again than the app closed by the system.
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { [images] _ in
            images.removeAllObjects()
        }
    }

    /// The longest side of any picture kept, as the photo viewer asks: the largest is 33 MB in memory.
    private static let largestSide = 3840

    nonisolated func cachedImage(for url: URL) -> UIImage? { cachedImage(for: url, maxPixelSize: nil) }

    nonisolated func cachedImage(for url: URL, maxPixelSize: Int?) -> UIImage? {
        images.object(forKey: Self.key(url, maxPixelSize) as NSURL)
    }

    /// `maxPixelSize` is for art no server can size, as a guide's: it is then decoded no larger than that.
    func image(for source: URL, maxPixelSize: Int? = nil) async -> UIImage? {
        let url = Self.key(source, maxPixelSize)
        if let cached = images.object(forKey: url as NSURL) { return cached }
        if var existing = downloads[url] {
            existing.waiters += 1
            downloads[url] = existing
            return await wait(for: existing, url: url)
        }

        let task = Task.detached(priority: .userInitiated) { () -> UIImage? in
            // A downloaded poster reads straight from disk.
            let fetched = source.isFileURL
                ? (try? Data(contentsOf: source)).map { ($0, URLResponse()) }
                : try? await ArtworkRequest.data(for: source, session: Self.session)
            guard let (data, response) = fetched,
                  ((response as? HTTPURLResponse)?.statusCode ?? 200) < 400 else {
                return nil
            }
            // Decode here, off the main thread, instead of at first draw.
            if let sized = Self.thumbnail(of: data, for: source, maxPixelSize: maxPixelSize) { return sized }
            var image = UIImage(data: data)
            if image == nil {
                image = await SVGRasterizer.decode(data, maxPixelSize: 512).map { UIImage(cgImage: $0) }
            }
            return image?.preparingForDisplay() ?? image
        }
        let download = Download(id: UUID(), task: task, waiters: 1)
        downloads[url] = download
        return await wait(for: download, url: url)
    }

    /// The same picture in two sizes is two entries. The fragment never reaches a server.
    private nonisolated static func key(_ url: URL, _ maxPixelSize: Int?) -> URL {
        maxPixelSize.flatMap { URL(string: "#\($0)px", relativeTo: url)?.absoluteURL } ?? url
    }

    /// Decoded straight to its size: the full picture never sits in memory.
    private nonisolated static func thumbnail(of data: Data, for url: URL, maxPixelSize: Int?) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat else { return nil }
        let side = maxPixelSize ?? ArtworkSizing.longestSide(filling: url, size: CGSize(width: width, height: height)) ?? largestSide
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: min(side, largestSide, Int(max(width, height))),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }

    private func wait(for download: Download, url: URL) async -> UIImage? {
        let image = await withTaskCancellationHandler {
            await download.task.value
        } onCancel: {
            Task { await self.dropWaiter(for: url, id: download.id) }
        }
        if downloads[url]?.id == download.id { downloads[url] = nil }
        if let image {
            let pixels = image.cgImage.map { $0.width * $0.height }
                ?? Int(image.size.width * image.size.height)
            images.setObject(image, forKey: url as NSURL, cost: pixels * 4)
        }
        return image
    }

    private func dropWaiter(for url: URL, id: UUID) {
        guard var download = downloads[url], download.id == id else { return }
        download.waiters -= 1
        if download.waiters > 0 {
            downloads[url] = download
        } else {
            downloads[url] = nil
            download.task.cancel()
        }
    }
}

/// Loads the pictures of a grid's next tiles while they are still below the screen, and gives up on those scrolled away.
@MainActor final class ArtworkAhead {
    private static let reach = 12
    private var loads: [Int: Task<Void, Never>] = [:]

    func appeared(_ index: Int, url: (Int) -> URL?) {
        for (other, load) in loads where abs(other - index) > 2 * Self.reach {
            load.cancel()
            loads[other] = nil
        }
        for next in index + 1...index + Self.reach where loads[next] == nil {
            guard let url = url(next), IOSArtworkCache.shared.cachedImage(for: url) == nil else { continue }
            loads[next] = Task(priority: .utility) { _ = await IOSArtworkCache.shared.image(for: url) }
        }
    }
}
