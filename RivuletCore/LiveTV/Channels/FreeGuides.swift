// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Public XMLTV guides Live TV reads by itself, so a provider's poor guide is completed without
/// anyone looking for an address. Each serves the channels of one country only: "beIN Sports 1"
/// is not the same station in France and in Turkey.
nonisolated enum FreeGuides {
    /// On unless the viewer turned it off.
    static let enabledKey = "liveTVFreeGuides"
    /// Whether they go before the provider's own guide, for one that is wrong rather than incomplete.
    static let comeFirstKey = "liveTVFreeGuidesFirst"

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    static var comeFirst: Bool { isEnabled && UserDefaults.standard.bool(forKey: comeFirstKey) }

    /// By country, the fullest guide first.
    static let all = [
        BackupGuide(name: "XMLTV France", url: URL(string: "https://xmltvfr.fr/xmltv/xmltv_fr.xml.gz")!, country: "fr"),
        epgShare("FR1", country: "fr"),
        epgShare("UK1", country: "gb"),
        epgShare("US2", country: "us"),
        epgShare("US_SPORTS1", country: "us"),
        epgShare("ES1", country: "es"),
        epgShare("PT1", country: "pt"),
    ]

    /// The guides to read after the viewer's own, `added`. One they added by hand is not read twice.
    static func guides(besides added: [BackupGuide], isEnabled: Bool = Self.isEnabled) -> [BackupGuide] {
        guard isEnabled else { return [] }
        return all.filter { guide in !added.contains { $0.id == guide.id } }
    }

    private static func epgShare(_ file: String, country: String) -> BackupGuide {
        BackupGuide(name: "EPGShare \(file)", url: URL(string: "https://epgshare01.online/epgshare01/epg_ripper_\(file).xml.gz")!,
                    country: country)
    }
}

/// The free guides' files, kept on the device: they are rebuilt once a day and weigh several megabytes,
/// too much to fetch at every launch. Never used for a viewer's own address, which can hold a password.
nonisolated enum FreeGuideFiles {
    private static let freshFor: TimeInterval = 12 * 3600
    /// A site that is down leaves the last file in use; they reach four or five days ahead.
    private static let usableFor: TimeInterval = 3 * 86_400

    typealias Download = @Sendable (URL) async throws -> Data

    static func data(from url: URL, in folder: URL = Self.defaultFolder, now: Date = Date(),
                     download: Download = Self.download) async throws -> Data {
        let file = folder.appending(path: url.lastPathComponent)
        let age = age(of: file, now: now)
        if let age, age < freshFor, let kept = try? Data(contentsOf: file) { return kept }
        do {
            let data = try await download(url)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // Without room to keep it, the guide still serves this time.
            try? data.write(to: file, options: .atomic)
            return data
        } catch {
            guard let age, age < usableFor, let kept = try? Data(contentsOf: file) else { throw error }
            return kept
        }
    }

    private static func age(of file: URL, now: Date) -> TimeInterval? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))
        return (attributes?[.modificationDate] as? Date).map(now.timeIntervalSince)
    }

    static var defaultFolder: URL { URL.cachesDirectory.appending(path: "FreeGuides", directoryHint: .isDirectory) }

    static let download: Download = { url in
        var request = URLRequest(url: url)
        request.setValue(LiveTVClientIdentity.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await BoundedDownload.data(for: request, limit: BoundedDownload.guideLimit)
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200...299).contains(status) {
            throw XMLTVParseError.httpError(status)
        }
        // An error page sent as a success would otherwise be kept for half a day.
        guard data.starts(with: [0x1f, 0x8b]) else { throw XMLTVParseError.notXML }
        return data
    }
}
