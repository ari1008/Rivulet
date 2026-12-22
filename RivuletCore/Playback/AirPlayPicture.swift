// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Where the picture of the playing title is.
nonisolated enum PlaybackScreen: Equatable, Sendable {
    case thisDevice
    /// A receiver shows it; this device is the remote control.
    case receiver(name: String)
    /// The receiver plays the sound only. `canMove`: the picture follows once the viewer says it is a TV.
    case soundOnly(name: String, canMove: Bool)

    var isElsewhere: Bool {
        if case .receiver = self { true } else { false }
    }
}

/// An AirPlay output looks the same whether it is a TV or a speaker, so a receiver counts as a TV once
/// it has shown a picture, or once the viewer says so. Remembered by receiver.
nonisolated struct AirPlayPicture {
    struct Route: Equatable, Sendable {
        let id: String
        let name: String
    }

    static let storageKey = "airPlayVideoReceivers"

    private let defaults: UserDefaults
    private(set) var videoReceivers: Set<String>

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        videoReceivers = Set(defaults.stringArray(forKey: Self.storageKey) ?? [])
    }

    mutating func noteShowsVideo(_ route: Route) {
        guard videoReceivers.insert(route.id).inserted else { return }
        defaults.set(videoReceivers.sorted(), forKey: Self.storageKey)
    }

    func showsVideo(_ route: Route?) -> Bool {
        route.map { videoReceivers.contains($0.id) } ?? false
    }

    /// - Parameters:
    ///   - pictureStaysHere: the engine draws this title itself, so no receiver can take the picture.
    ///   - canMove: it would load the title another way for a TV.
    ///   - isExternal: AVPlayer says another screen has the picture. It drops for a moment while an item
    ///     is replaced, so a known TV on the route counts too.
    func screen(route: Route?, pictureStaysHere: Bool, canMove: Bool, isExternal: Bool) -> PlaybackScreen {
        if let route, pictureStaysHere { return .soundOnly(name: route.name, canMove: canMove && !showsVideo(route)) }
        if isExternal || showsVideo(route) { return .receiver(name: route?.name ?? String(localized: "TV")) }
        return .thisDevice
    }
}
