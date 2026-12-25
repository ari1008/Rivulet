// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

//
//  LiveTVContainerView.swift
//  Rivulet
//
//  Container view that switches between the Live TV layouts based on user settings
//

import SwiftUI

// MARK: - Live TV Layout Option

/// Raw values are what `liveTVLayout` stores, so they never change.
enum LiveTVLayout: String, CaseIterable, CustomStringConvertible {
    /// The channels in a list, beside what the focused one shows (UIKit).
    case channels = "Channels"
    case guide = "Guide"
    /// Shelves of live cards, after the Apple TV app (UIKit).
    case browse = "Browse"

    var description: String {
        switch self {
        case .channels: return String(localized: "Channels")
        case .guide: return String(localized: "Guide")
        case .browse: return String(localized: "What's On")
        }
    }

    /// With nothing saved, or a saved layout that no longer exists.
    static let fallback: LiveTVLayout = .channels

    /// The stored one.
    static var current: LiveTVLayout {
        UserDefaults.standard.string(forKey: "liveTVLayout").flatMap(LiveTVLayout.init) ?? .fallback
    }

    /// SF Symbol name.
    var icon: String {
        switch self {
        case .channels: "list.and.film"
        case .guide: "list.bullet.rectangle"
        case .browse: "square.grid.2x2"
        }
    }

    /// Whether the page leaves the top of the screen to the shell's bar.
    var hasTopBar: Bool { self == .channels }
}

// MARK: - Live TV Container View

struct LiveTVContainerView: View {
    /// Optional source ID to filter channels. nil = show all sources.
    var sourceIdFilter: String?

    @AppStorage("liveTVLayout") private var layout = LiveTVLayout.fallback
    @StateObject private var dataStore = LiveTVDataStore.shared

    var body: some View {
        Group {
            switch layout {
            case .channels:
                LiveChannelPageBridge(sourceId: sourceIdFilter)
                    .ignoresSafeArea()
                    .id(sourceIdFilter ?? "all")
            case .guide:
                GuideLayoutView(sourceIdFilter: sourceIdFilter)
            case .browse:
                LiveBrowseBridge(sourceIdFilter: sourceIdFilter)
                    .ignoresSafeArea()
                    .id(sourceIdFilter ?? "all")
            }
        }
        .task {
            // Elevate EPG loading priority when user visits Live TV
            await dataStore.elevatePreloadPriority()
            // ...and re-fetch when what we already have has gone stale (older
            // than 30 minutes, or a window that no longer covers now). Both
            // layouts below only load when their data is EMPTY, so without
            // this a returning visit keeps showing an outdated — or
            // entirely past-dated, hence blank — grid.
            await dataStore.refreshIfStale()
        }
    }
}

/// Hosts the UIKit list of channels, as `LiveBrowseBridge` does its layout.
private struct LiveChannelPageBridge: UIViewControllerRepresentable {
    let sourceId: String?

    func makeUIViewController(context: Context) -> LiveChannelPageViewController {
        LiveChannelPageViewController(sourceId: sourceId) { UIHostingController(rootView: GuideLayoutView(sourceIdFilter: sourceId)) }
    }

    func updateUIViewController(_ page: LiveChannelPageViewController, context: Context) {}
}

/// Hosts the UIKit Browse layout. `.id` on the source rebuilds it when the
/// sidebar switches Live TV sources.
private struct LiveBrowseBridge: UIViewControllerRepresentable {
    let sourceIdFilter: String?

    func makeUIViewController(context: Context) -> LiveBrowseViewController {
        LiveBrowseViewController(sourceIdFilter: sourceIdFilter)
    }

    func updateUIViewController(_ uiViewController: LiveBrowseViewController, context: Context) {}
}

#Preview {
    LiveTVContainerView()
}
