// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import CryptoKit
import Foundation

/// A subtitle file added to a title on this device, from an online source or a folder.
nonisolated struct AddedSubtitle: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
    /// ISO 639-1.
    let language: String?
    let format: SubtitleFile.Format
    var isHearingImpaired = false
    var isForced = false
    /// `OnlineSubtitle.id`; nil for a file the person picked.
    var onlineID: String?

    fileprivate var fileName: String { "\(id.uuidString).\(format.rawValue)" }
    fileprivate var picturesName: String { "\(id.uuidString).sub" }
}

/// Keeps the added files beside the app's data, so a title opens with them again, offline too.
@MainActor
final class AddedSubtitleStore {
    /// One title's files, and the one that was on when it was last played.
    struct Title: Codable, Equatable {
        var files: [AddedSubtitle] = []
        var selected: UUID?
    }

    static let shared = AddedSubtitleStore(directory: .applicationSupportDirectory.appending(path: "Subtitles"))

    private let directory: URL
    /// Read once: the player asks at every tick.
    private var titles: [String: Title] = [:]

    init(directory: URL) { self.directory = directory }

    func title(_ key: String) -> Title {
        if let known = titles[key] { return known }
        var title = (try? Data(contentsOf: index(key))).flatMap { try? JSONDecoder().decode(Title.self, from: $0) } ?? Title()
        title.files.removeAll { !FileManager.default.fileExists(atPath: url(of: $0, in: key).path) }
        if !title.files.contains(where: { $0.id == title.selected }) { title.selected = nil }
        titles[key] = title
        return title
    }

    func url(of file: AddedSubtitle, in key: String) -> URL { folder(key).appending(path: file.fileName) }

    /// Saves the file and marks it as the one in use. The same online subtitle twice is kept once.
    func add(_ file: SubtitleFile, name: String, language: String?, from online: OnlineSubtitle? = nil, to key: String) throws -> AddedSubtitle {
        var title = title(key)
        if let online, let known = title.files.first(where: { $0.onlineID == online.id }) {
            title.selected = known.id
            try save(title, key)
            return known
        }
        let added = AddedSubtitle(id: UUID(), name: name, language: language, format: file.format,
                                  isHearingImpaired: online?.isHearingImpaired ?? false, isForced: online?.isForced ?? false,
                                  onlineID: online?.id)
        try FileManager.default.createDirectory(at: folder(key), withIntermediateDirectories: true)
        try file.data.write(to: url(of: added, in: key), options: .atomic)
        // The engine opens the pair by name, side by side.
        try file.pictures?.write(to: folder(key).appending(path: added.picturesName), options: .atomic)
        title.files.append(added)
        title.selected = added.id
        try save(title, key)
        return added
    }

    /// Nil when another subtitle, or none, is on.
    func select(_ id: UUID?, in key: String) {
        var title = title(key)
        guard title.selected != id, !title.files.isEmpty else { return }
        title.selected = id
        try? save(title, key)
    }

    func remove(_ id: UUID, from key: String) {
        var title = title(key)
        guard let file = title.files.first(where: { $0.id == id }) else { return }
        try? FileManager.default.removeItem(at: url(of: file, in: key))
        try? FileManager.default.removeItem(at: folder(key).appending(path: file.picturesName))
        title.files.removeAll { $0.id == id }
        if title.selected == id { title.selected = nil }
        if title.files.isEmpty {
            titles[key] = title
            try? FileManager.default.removeItem(at: folder(key))
        } else {
            try? save(title, key)
        }
    }

    private func save(_ title: Title, _ key: String) throws {
        try JSONEncoder().encode(title).write(to: index(key), options: .atomic)
        titles[key] = title
    }

    private func index(_ key: String) -> URL { folder(key).appending(path: "index.json") }

    /// A key holds slashes and server names, so the folder is named by its hash.
    private func folder(_ key: String) -> URL {
        let hash = SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return directory.appending(path: hash)
    }
}

extension PlexPlaybackRequest {
    /// Names the title for its added subtitles, the same streamed or downloaded. Nil when added files can't fit it:
    /// a title in several files would need one subtitle for each.
    var addedSubtitlesKey: String? {
        guard !isStacked else { return nil }
        if let ref = providerPlayback?.item.ref { return "\(ref.providerID)|\(ref.itemID)" }
        guard let item = item.ratingKey else { return nil }
        let server = isLocal ? downloadProviderID : nil
        return "\(server ?? DownloadIdentity.plexProviderID(machineID: self.item.serverID ?? ClientHost.offline.currentServerID))|\(item)"
    }
}
