// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// Live TV tab root. Opens on the viewer's own channels; the chips and the menu reach everything else.
/// The root supplies the NavigationStack.
struct IOSLiveTVView: View {
    /// The stack this page is the root of: Sport, the guide and the recordings open on it.
    @Binding var path: NavigationPath
    @ObservedObject private var store = LiveTVDataStore.shared
    @StateObject private var model = LiveTVPageModel()
    @State private var showingAddSource = false

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppTheme.background)
            .navigationTitle(String(localized: "livetv.title", defaultValue: "Live TV"))
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .scrollEdgeEffectHidden(true, for: .top)
            .navigationDestination(for: IOSLiveRoute.self) { route in
                switch route {
                case .guide: IOSLiveGuidePage(model: model)
                case .recordings: IOSLiveRecordingsView()
                }
            }
            .sportDestinations()
            .sheet(isPresented: $showingAddSource) { IOSLiveAddSourceSheet() }
            .task(id: store.hasConfiguredSources) {
                guard store.hasConfiguredSources else { return }
                await store.elevatePreloadPriority()
                await store.refreshIfStale()
                await store.refreshScheduledRecordings()
            }
    }

    @ViewBuilder
    private var content: some View {
        if !store.hasConfiguredSources {
            noSource.toolbar { IOSAccountToolbarItem() }
        } else if !store.hasChannels {
            noChannels.toolbar { IOSAccountToolbarItem() }
        } else {
            IOSLiveBrowseView(model: model, path: $path)
        }
    }

    private var noSource: some View {
        ContentUnavailableView {
            Label("Add a Live TV Source", systemImage: "play.tv")
        } description: {
            Text("Connect Plex Live TV, Dispatcharr, or a playlist from your provider.")
        } actions: {
            Button("Add Source") { showingAddSource = true }.buttonStyle(.appProminent)
        }
    }

    private var noChannels: some View {
        ScrollView {
            Group {
                if store.isLoadingChannels {
                    ProgressView()
                } else {
                    ContentUnavailableView {
                        Label("No Channels", systemImage: "antenna.radiowaves.left.and.right.slash")
                    } description: {
                        Text(store.channelsError ?? String(localized: "Your Live TV sources returned no channels."))
                    } actions: {
                        Button("Try Again") { Task { await store.refreshChannels() } }.buttonStyle(.appRaised)
                    }
                }
            }
            .containerRelativeFrame([.horizontal, .vertical])
        }
        .refreshable { await store.refreshChannels() }
    }
}
