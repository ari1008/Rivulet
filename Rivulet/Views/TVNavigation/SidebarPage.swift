// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// A page of the app's own in the sidebar, beside Live TV. The viewer can move or hide each,
/// like a library: its key joins the same stored order and the same hidden set.
enum SidebarPage: String, CaseIterable {
    case collections, channels, sport, requests

    var key: String { SidebarArrangement.page(rawValue) }

    var title: String {
        switch self {
        case .channels: String(localized: "Channels")
        case .sport: String(localized: "Sport")
        case .collections: String(localized: "Collections")
        case .requests: String(localized: "Requests")
        }
    }

    /// SF Symbol name.
    var icon: String {
        switch self {
        case .channels: "star.square.on.square.fill"
        case .sport: "sportscourt.fill"
        case .collections: "square.stack.fill"
        case .requests: "tray.and.arrow.down.fill"
        }
    }

    /// The pages with something to show.
    static func offered(hasLiveTV: Bool, hasSeerr: Bool, hasLibraries: Bool) -> [SidebarPage] {
        allCases.filter { page in
            switch page {
            case .channels, .sport: hasLiveTV
            case .requests: hasSeerr
            case .collections: hasLibraries
            }
        }
    }
}
