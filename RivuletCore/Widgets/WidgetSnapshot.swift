// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// What the Home Screen widgets draw. The app writes it with its posters; the widgets only read, so
/// they need no server address, token or network. Compiled into the app and the widget extension.
nonisolated struct WidgetSnapshot: Codable, Equatable, Sendable {
    struct Title: Codable, Hashable, Identifiable, Sendable {
        let id: String
        let name: String
        /// The next episode's number, or the year.
        let detail: String?
        /// Opens the title in the app.
        let link: URL?
        /// 0 to 1, for a title that was started.
        let progress: Double?
        /// The poster's file in the shared folder.
        var poster: String?
    }

    var toWatch: [Title] = []
    var arrivals: [Title] = []
}

/// The folder the app and its widgets share.
nonisolated struct WidgetStore: Sendable {
    /// The app group in `RivuletiOS.entitlements` and `RivuletWidgets.entitlements`.
    static let appGroup = "group.com.bain.Rivulet"

    let folder: URL

    init(folder: URL) { self.folder = folder }

    /// Nil in a copy of the app signed without the app group.
    init?() {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroup) else { return nil }
        self.init(folder: container.appending(path: "Library/Caches/Widgets", directoryHint: .isDirectory))
    }

    private var file: URL { folder.appending(path: "snapshot.json") }

    func read() -> WidgetSnapshot {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(WidgetSnapshot.self, from: $0) } ?? WidgetSnapshot()
    }

    func posterURL(_ name: String) -> URL { folder.appending(path: name) }

    func hasPoster(_ name: String) -> Bool { FileManager.default.fileExists(atPath: posterURL(name).path) }

    func writePoster(_ data: Data, name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: posterURL(name), options: .atomic)
    }

    /// Writes the snapshot, then removes the posters it no longer names.
    func write(_ snapshot: WidgetSnapshot) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: file, options: .atomic)
        let kept = Set((snapshot.toWatch + snapshot.arrivals).compactMap(\.poster) + [file.lastPathComponent])
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where !kept.contains(name) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }
}
