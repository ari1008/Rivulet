// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// What the chips on top of an iPhone's Home open.
enum IOSHomeShortcut: Hashable {
    case films, series, iptv, collections, tonight
    /// Discover, or what was picked to stand after Home, while Sport has taken its tab.
    case second(title: String)

    var title: String {
        switch self {
        case .films: String(localized: "Movies")
        case .series: String(localized: "TV Shows")
        case .iptv: String(localized: "IPTV Movies & Shows")
        case .collections: String(localized: "Collections")
        case .tonight: String(localized: "Tonight for You")
        case .second(let title): title
        }
    }
}

struct IOSHomeShortcuts: View {
    /// Nil while the page has a tab of its own.
    let secondTitle: String?
    @EnvironmentObject private var browse: BrowseStore
    @ObservedObject private var iptv = IPTVLibraries.shared

    private var shortcuts: [IOSHomeShortcut] {
        let kinds = Set(browse.shownLibraries.map(\.kind))
        return (kinds.contains(.shows) ? [.series] : []) + (kinds.contains(.movies) ? [.films] : [])
            + (iptv.libraries.isEmpty ? [] : [.iptv]) + (secondTitle.map { [.second(title: $0)] } ?? [])
            + (browse.collectionLibraries.isEmpty ? [] : [.collections]) + [.tonight]
    }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(shortcuts, id: \.self) { shortcut in
                    NavigationLink(value: shortcut) { IOSChipLabel(title: shortcut.title) }.buttonStyle(.plain)
                }
            }
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, IOSShelfGeometry.leading, for: .scrollContent)
    }
}

extension View {
    /// The pages of Home's chips. The root of Home's stack registers them.
    func homeShortcutDestinations() -> some View {
        navigationDestination(for: IOSHomeShortcut.self) { shortcut in
            Group {
                switch shortcut {
                case .films: IOSAllTitlesPage(kind: .movies)
                case .series: IOSAllTitlesPage(kind: .shows)
                case .iptv: IOSIPTVLibraryView()
                case .collections: IOSCollectionsView()
                case .tonight: IOSTonightView()
                case .second: IOSSecondTabPage(showsAccount: false)
                }
            }
            .iosPlexActionHost()
        }
    }
}
