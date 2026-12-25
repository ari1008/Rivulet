// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

extension LiveTVScope {
    /// The page's name, on its chip and over it.
    func title(lineup: CountryLineup?) -> String {
        switch self {
        case .mine: String(localized: "My Channels")
        case .whatsOn: String(localized: "What's On")
        case .allChannels: String(localized: "All Channels")
        case .countries: String(localized: "All Countries")
        case .country(let id): lineup?.countries.first { $0.id == id }?.title ?? CountryLineup.name(of: id)
        case .list(let id): ChannelListStore.shared.list(id)?.name ?? ""
        case .folder(let folder): folder.title
        }
    }
}
