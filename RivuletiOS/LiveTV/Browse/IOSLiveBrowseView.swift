// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Live TV once there are channels: the pages as chips, and the page picked under them. On an iPad, the list stays
/// beside what the chosen channel shows.
struct IOSLiveBrowseView: View {
    @ObservedObject var model: LiveTVPageModel
    @Binding var path: NavigationPath
    @ObservedObject private var store = LiveTVDataStore.shared
    @ObservedObject private var lists = ChannelListStore.shared
    @ObservedObject private var locks = FolderLockStore.shared
    @ObservedObject private var adults = AdultLock.shared
    @StateObject private var homeModel = LiveHomeModel()
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showingMenu = false
    /// Nil until the viewer picks one: the featured channel then shows.
    @State private var chosen: UnifiedChannel?

    private var isWide: Bool { sizeClass == .regular }

    var body: some View {
        IOSLiveActionHost(channels: model.current?.channels ?? []) { actions in
            VStack(spacing: 0) {
                IOSLiveIssueBanner()
                if isWide, showsList { columns(actions) } else { single(actions) }
            }
        }
        .toolbar { toolbar }
        .sheet(isPresented: $showingMenu) { menu }
        .onAppear(perform: model.readCountries)
        .task { await homeModel.follow(model) }
        .task { await homeModel.followMatches() }
        .task(id: store.isLoadingEPG) { if !store.isLoadingEPG { await homeModel.findMatchChannels() } }
        .onChange(of: model.scope) { chosen = nil }
        .onChange(of: lists.lists) { leaveIfGone() }
        .onChange(of: locks.hidden) { leaveIfGone() }
        .onChange(of: adults.shield) { leaveIfGone() }
        .onChange(of: isEmpty) { leaveIfGone() }
        .onChange(of: model.catalog.channels.count) { if let chosen, model.catalog.channels(withIds: [chosen.id]).isEmpty { self.chosen = nil } }
    }

    // MARK: Layout

    /// Rows, countries and an empty page take the whole width.
    private var showsList: Bool {
        ![.whatsOn, .countries].contains(model.scope) && (model.isCatchingUp || model.current?.sections.isEmpty == false)
    }

    private var isEmpty: Bool { !model.isCatchingUp && model.current?.sections.isEmpty == true }

    private func single(_ actions: IOSLiveActions) -> some View {
        VStack(spacing: 0) {
            chips.padding(.bottom, 8)
            page(actions).refreshable { await reload() }
        }
    }

    private func columns(_ actions: IOSLiveActions) -> some View {
        GeometryReader { proxy in
            HStack(alignment: .top, spacing: 24) {
                VStack(spacing: 8) {
                    chips
                    list(actions, selection: Binding(get: { shown }, set: { chosen = $0 })).refreshable { await reload() }
                }
                .frame(width: min(420, proxy.size.width * 0.44))
                Group {
                    if let shown {
                        IOSChannelPane(channel: shown, match: chosen == nil ? featured?.match : nil, actions: actions)
                    } else {
                        Color.clear
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.trailing, IOSShelfGeometry.leading)
            }
        }
    }

    /// The channel in the pane: the one picked, else the featured one, else the first of the list.
    private var shown: UnifiedChannel? { chosen ?? featured?.channel ?? model.current?.channels.first }
    private var featured: FeaturedProgramme? { model.scope == .mine ? homeModel.home?.featured : nil }

    // MARK: Pages

    @ViewBuilder
    private func page(_ actions: IOSLiveActions) -> some View {
        switch model.scope {
        case .mine:
            if let home = homeModel.home {
                IOSLiveHomeView(home: home, actions: actions, openPage: { model.scope = $0 }, openSport: openSport)
            } else {
                loading
            }
        case .whatsOn: IOSLiveWhatsOnView(actions: actions)
        case .countries:
            if let lineup = model.lineup { IOSCountriesView(countries: lineup.countries) { model.scope = $0 } } else { loading }
        case .allChannels, .country, .list, .folder: list(actions, selection: nil)
        }
    }

    @ViewBuilder
    private func list(_ actions: IOSLiveActions, selection: Binding<UnifiedChannel?>?) -> some View {
        if let page = model.current, !page.sections.isEmpty {
            IOSChannelListView(page: page, actions: actions, selection: selection)
        } else if model.isCatchingUp {
            loading
        } else if model.scope == .mine {
            IOSNoFavoritesView { model.scope = .allChannels }.frame(maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label("No Channels", systemImage: "list.bullet")
            } description: {
                Text("Touch and hold a channel, then choose Add to List.")
            }
        }
    }

    private var loading: some View { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }

    // MARK: Chips and menu

    private var chips: some View {
        let shortcuts = LiveTVShortcuts.all(countries: model.lineup?.countries ?? [], lists: lists.lists, current: model.scope)
        return IOSChipBar(values: shortcuts, selection: .page(model.scope), title: title) { shortcut in
            switch shortcut {
            case .page(let scope): model.scope = scope
            case .sport: openSport()
            }
        }
    }

    private func title(_ shortcut: LiveTVShortcut) -> String {
        switch shortcut {
        case .page(let scope): scope.title(lineup: model.lineup)
        case .sport: String(localized: "Sport")
        }
    }

    private func openSport() { path.append(IOSSportRoute.home) }

    private var menu: some View {
        NavigationStack {
            IOSLiveTVMenu(scope: Binding(get: { model.scope }, set: { model.scope = $0; showingMenu = false }), catalog: model.catalog,
                          openSport: { showingMenu = false; openSport() },
                          openRecordings: { showingMenu = false; path.append(IOSLiveRoute.recordings) })
            .navigationTitle("Folders and Lists")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { showingMenu = false } } }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Folders and Lists", systemImage: "folder") { showingMenu = true }
            NavigationLink(value: IOSLiveRoute.guide) { Label("Guide", systemImage: "calendar") }
        }
        IOSAccountToolbarItem()
    }

    // MARK: Changes

    /// The list was deleted, the folder locked, or the country or folder is no longer read (`FolderChoice`).
    private func leaveIfGone() {
        switch model.scope {
        case .list(let id) where lists.list(id) == nil: model.scope = .mine
        case .folder(let folder) where locks.hidden.contains(folder) || adults.shield.hides([folder], isAdult: false): model.scope = .mine
        case .country, .folder: if isEmpty { model.scope = .mine }
        default: break
        }
    }

    private func reload() async {
        await store.refreshChannels()
        await store.refreshGuides()
        await store.refreshScheduledRecordings()
    }
}
