// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import CryptoKit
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

    static let all = everyday + world

    /// Read as soon as the lineup has channels of theirs. By country, the fullest guide first.
    static let everyday = [
        BackupGuide(name: "XMLTV France", url: URL(string: "https://xmltvfr.fr/xmltv/xmltv_fr.xml.gz")!, country: "fr"),
        epgShare("FR1", country: "fr"),
        epgShare("UK1", country: "gb"),
        epgShare("US2", country: "us"),
        epgShare("US_SPORTS1", country: "us"),
        epgShare("ES1", country: "es"),
        epgShare("PT1", country: "pt"),
    ]

    /// The rest of the world, over 100 MB together: read once the viewer looks at a channel of the country
    /// (`FreeGuideCountries`).
    static let world = [
        // Europe
        epgShare("BE2", country: "be"), epgShare("CH1", country: "ch"), epgShare("LU1", country: "lu"),
        epgShare("DE1", country: "de"), epgShare("AT1", country: "at"), epgShare("IT1", country: "it"),
        epgShare("NL1", country: "nl"), epgShare("IE1", country: "ie"), epgShare("MT1", country: "mt"),
        epgShare("DK1", country: "dk"), epgShare("SE1", country: "se"), epgShare("NO1", country: "no"),
        epgShare("FI1", country: "fi"), epgShare("LT1", country: "lt"), epgShare("LV1", country: "lv"),
        epgShare("PL1", country: "pl"), epgShare("CZ1", country: "cz"), epgShare("SK1", country: "sk"),
        epgShare("HU1", country: "hu"), epgShare("RO1", country: "ro"), epgShare("RO2", country: "ro"),
        epgShare("BG1", country: "bg"), epgShare("GR1", country: "gr"), epgShare("CY1", country: "cy"),
        epgShare("AL1", country: "al"), epgShare("BA1", country: "ba"), epgShare("HR1", country: "hr"),
        epgShare("RS1", country: "rs"), epgShare("UA1", country: "ua"), epgShare("TR3", country: "tr"),
        epgShare("TR1", country: "tr"),
        // Americas
        epgShare("CA2", country: "ca"), epgShare("MX1", country: "mx"), epgShare("BR1", country: "br"),
        epgShare("BR2", country: "br"), epgShare("AR1", country: "ar"), epgShare("CL1", country: "cl"),
        epgShare("CO1", country: "co"), epgShare("PE1", country: "pe"), epgShare("UY1", country: "uy"),
        epgShare("EC1", country: "ec"), epgShare("CR1", country: "cr"), epgShare("PA1", country: "pa"),
        epgShare("DO1", country: "do"), epgShare("SV1", country: "sv"), epgShare("JM1", country: "jm"),
        // Africa and the Middle East
        epgShare("ZA1", country: "za"), epgShare("KE1", country: "ke"), epgShare("NG1", country: "ng"),
        epgShare("AE1", country: "ae"), epgShare("SA2", country: "sa"), epgShare("IL1", country: "il"),
        // Asia and Oceania
        epgShare("IN1", country: "in"), epgShare("IN4", country: "in"), epgShare("JP1", country: "jp"),
        epgShare("JP2", country: "jp"), epgShare("KR1", country: "kr"), epgShare("HK1", country: "hk"),
        epgShare("SG1", country: "sg"), epgShare("MY1", country: "my"), epgShare("PH2", country: "ph"),
        epgShare("ID1", country: "id"), epgShare("VN1", country: "vn"), epgShare("AU1", country: "au"),
        epgShare("NZ1", country: "nz"),
    ]

    /// The guides to read after the viewer's own, `added`: the everyday ones and those of `countries`.
    /// One they added by hand is not read twice.
    static func guides(besides added: [BackupGuide], countries: [String] = FreeGuideCountries.saved(),
                       isEnabled: Bool = Self.isEnabled) -> [BackupGuide] {
        guard isEnabled else { return [] }
        return (everyday + world(of: countries)).filter { guide in !added.contains { $0.id == guide.id } }
    }

    static func world(of countries: [String]) -> [BackupGuide] {
        world.filter { $0.country.map(countries.contains) ?? false }
    }

    private static func epgShare(_ file: String, country: String) -> BackupGuide {
        BackupGuide(name: "EPGShare \(file)", url: URL(string: "https://epgshare01.online/epgshare01/epg_ripper_\(file).xml.gz")!,
                    country: country)
    }
}

/// Public guides' files, kept on the device: they are rebuilt once or twice a day and weigh several megabytes,
/// too much to fetch at every launch.
nonisolated enum FreeGuideFiles {
    private static let freshFor: TimeInterval = 12 * 3600
    /// A site that is down leaves the last file in use; they reach four or five days ahead.
    private static let usableFor: TimeInterval = 3 * 86_400

    typealias Download = @Sendable (URL) async throws -> Data

    /// Whether `url` leads to a compressed file anyone can read, and not to a provider's page, which answers for one account.
    static func keeps(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "gz" && url.query() == nil && url.user() == nil
    }

    /// Never the address itself: it can hold a password, whatever it looks like.
    private static func fileName(for url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func data(from url: URL, in folder: URL = Self.defaultFolder, now: Date = Date(),
                     download: Download = Self.download) async throws -> Data {
        let file = folder.appending(path: fileName(for: url))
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
