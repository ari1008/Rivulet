// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import Foundation
import Network

/// A Chromecast, or a TV with Google Cast built in, found on the local network.
nonisolated struct CastDevice: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let model: String?
    let endpoint: NWEndpoint

    init(id: String, name: String, model: String? = nil, endpoint: NWEndpoint) {
        self.id = id
        self.name = name
        self.model = model
        self.endpoint = endpoint
    }

    /// `txt` is the device's Bonjour record: `id`, `fn` (its name), `md` (model), `ca` (what it can do).
    /// Nil for speakers and displays without a picture, which could not show a film.
    init?(serviceName: String, txt: [String: String], endpoint: NWEndpoint) {
        let showsVideo = 1
        if let abilities = txt["ca"].flatMap(Int.init), abilities & showsVideo == 0 { return nil }
        self.init(id: txt["id"] ?? serviceName, name: txt["fn"] ?? serviceName, model: txt["md"], endpoint: endpoint)
    }
}

/// Looks for Cast devices while someone could pick one. iOS asks for local network access the first time.
@MainActor
final class CastBrowser: ObservableObject {
    static let shared = CastBrowser()
    static let serviceType = "_googlecast._tcp"

    @Published private(set) var devices: [CastDevice] = []
    private var browser: NWBrowser?
    private var users = 0

    /// Every `start` is paired with a `stop`.
    func start() {
        users += 1
        if browser == nil { browse() }
    }

    func stop() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        browser?.cancel()
        browser = nil
    }

    private func browse() {
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Self.serviceType, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let found = results.compactMap { result -> CastDevice? in
                guard case .service(let name, _, _, _) = result.endpoint else { return nil }
                let txt: [String: String] = if case .bonjour(let record) = result.metadata { record.dictionary } else { [:] }
                return CastDevice(serviceName: name, txt: txt, endpoint: result.endpoint)
            }
            Task { @MainActor in self?.show(found) }
        }
        browser.stateUpdateHandler = { [weak self] state in
            guard case .failed = state else { return }
            Task { @MainActor in self?.restart() }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    /// A device on two network interfaces is found twice.
    private func show(_ found: [CastDevice]) {
        var seen: Set<String> = []
        devices = found.filter { seen.insert($0.id).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func restart() {
        browser?.cancel()
        browser = nil
        if users > 0 { browse() }
    }
}
