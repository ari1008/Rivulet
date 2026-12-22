// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import SwiftUI
import UIKit

/// Up to four live channels on screen, one of them with sound. Each tile is a whole Live TV
/// session, so it recovers from a cut like the full-screen player and moves there without a new join.
@MainActor
final class IOSMultiview: ObservableObject {
    struct Tile: Identifiable {
        let id = UUID()
        let session: IOSLivePlayback
        let surface: UIView
    }

    static let capacity = 4
    /// Opened with fewer than two channels, so it asks for another.
    let asksForChannel: Bool

    @Published private(set) var tiles: [Tile] = [] { didSet { settle() } }
    @Published private(set) var audibleId: UUID?
    /// The big tile; nil shows them all at one size.
    @Published private(set) var mainId: UUID?
    /// A channel held back because its subscription has no stream left.
    @Published var shortage: StreamShortage?

    private let store = LiveTVDataStore.shared
    private var cancellables = Set<AnyCancellable>()

    var canAdd: Bool { tiles.count < Self.capacity }
    var channelIds: Set<String> { Set(tiles.map(\.session.channel.id)) }

    init(adopting running: Tile?, adding channel: UnifiedChannel?) {
        asksForChannel = running == nil || channel == nil
        if let running {
            prepare(running)
            tiles = [running]
            settle()
        }
        // Nobody sees the tiles then, and four streams are a lot to keep pulling.
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.tiles.forEach(Self.stop) }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in self?.tiles.forEach(Self.begin) }
            .store(in: &cancellables)
        if let channel { Task { await add(channel) } }
    }

    // MARK: Tiles

    /// Adds a channel, unless its subscription has no stream left: `shortage` then asks first.
    func add(_ channel: UnifiedChannel, evenIfShort: Bool = false) async {
        if let shown = tiles.first(where: { $0.session.channel.id == channel.id }) { return listen(to: shown.id) }
        if !evenIfShort, let shortage = await store.shortage(adding: channel, watching: tiles.map(\.session.channel)) {
            self.shortage = shortage
            return
        }
        guard canAdd, !channelIds.contains(channel.id) else { return }
        let session = IOSLivePlayback(channel: channel)
        let surface = AetherPlayer.makeRenderSurface()
        session.player.bind(surface: surface)
        let tile = Tile(session: session, surface: surface)
        prepare(tile)
        tiles.append(tile)
        Self.begin(tile)
    }

    func remove(_ id: UUID) {
        guard let tile = take(id) else { return }
        Self.stop(tile)
        tile.session.player.unbind(surface: tile.surface)
    }

    /// Lets a tile go with its stream still running, for the full-screen player.
    func take(_ id: UUID) -> Tile? {
        guard let index = tiles.firstIndex(where: { $0.id == id }) else { return nil }
        let tile = tiles.remove(at: index)
        tile.session.isTile = false
        tile.session.takenChannels = { [] }
        return tile
    }

    func end() {
        cancellables.removeAll()
        let ended = tiles
        tiles = []
        for tile in ended {
            Self.stop(tile)
            tile.session.player.unbind(surface: tile.surface)
        }
    }

    // MARK: Sound and size

    func listen(to id: UUID) {
        audibleId = id
        for tile in tiles { tile.session.player.setMuted(tile.id != id) }
    }

    func enlarge(_ id: UUID?) {
        mainId = id
        if let id { listen(to: id) }
    }

    /// Keeps one tile audible, and forgets a big tile that left.
    private func settle() {
        if !tiles.contains(where: { $0.id == mainId }) || tiles.count < 2 { mainId = nil }
        if let first = tiles.first, !tiles.contains(where: { $0.id == audibleId }) { listen(to: first.id) }
    }

    private func prepare(_ tile: Tile) {
        tile.session.isTile = true
        tile.session.takenChannels = { [weak self] in self?.channelIds ?? [] }
        tile.session.player.setMuted(tile.id != audibleId)
    }

    private static func begin(_ tile: Tile) {
        Task { await tile.session.begin() }
    }

    private static func stop(_ tile: Tile) {
        tile.session.end()
        tile.session.player.stop()
    }
}
