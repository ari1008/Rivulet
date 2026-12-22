// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import CryptoKit
import Foundation
import ImageIO

/// What the app tells its widgets about sport. They read the scores themselves, from the same public sources.
nonisolated struct TeamWidgetState: Codable, Equatable, Sendable {
    var teams: [SportTeam] = []
    var hidesScores = false
    /// Matches whose result may show all the same.
    var revealed: Set<String> = []

    func shown(_ event: SportEvent) -> SportEvent {
        hidesScores && !revealed.contains(event.id) ? event.withoutResult : event
    }
}

/// The folder the app shares with its team widget and Live Activities.
nonisolated struct TeamWidgetStore: Sendable {
    let folder: URL

    init(folder: URL) { self.folder = folder }

    /// Nil in a copy of the app signed without the app group.
    init?() {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetStore.appGroup) else { return nil }
        self.init(folder: container.appending(path: "Library/Caches/Sport", directoryHint: .isDirectory))
    }

    private var file: URL { folder.appending(path: "teams.json") }

    func read() -> TeamWidgetState {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(TeamWidgetState.self, from: $0) } ?? TeamWidgetState()
    }

    func write(_ state: TeamWidgetState) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: file, options: .atomic)
    }

    // MARK: Crests

    /// Where a team's crest is, once saved. A Live Activity cannot download one.
    func crestURL(_ teamId: String) -> URL {
        let name = SHA256.hash(data: Data(teamId.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return folder.appending(path: name + ".png")
    }

    /// Downloads the missing crests, made small: a widget has little memory.
    func saveCrests(of teams: [SportTeam]) async {
        await withTaskGroup(of: Void.self) { group in
            for team in teams {
                guard let logo = team.logo, !FileManager.default.fileExists(atPath: crestURL(team.id).path) else { continue }
                group.addTask {
                    guard let (data, _) = try? await URLSession.shared.data(from: logo) else { return }
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    Self.writeThumbnail(of: data, to: crestURL(team.id))
                }
            }
        }
    }

    private static func writeThumbnail(of data: Data, to url: URL) {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 132] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              let target = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(target, image, nil)
        CGImageDestinationFinalize(target)
    }
}
