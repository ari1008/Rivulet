// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The guide of the page it was opened from: one channel per line, along the hours.
struct IOSLiveGuidePage: View {
    @ObservedObject var model: LiveTVPageModel
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// The one on screen, whether picked or scrolled to.
    @State private var period = GuidePeriod.now
    @State private var jump = IOSGuideJump()
    @State private var isSearching = false
    @State private var query = ""
    /// The channels the query matches; nil without one.
    @State private var found: LiveTVPageModel.Page?

    /// What was searched, so that another page or query makes it stale.
    private struct Search: Equatable {
        let query: String
        let scope: LiveTVScope
        let channels: Int
    }

    var body: some View {
        IOSLiveActionHost(channels: model.current?.channels ?? []) { actions in
            VStack(spacing: 0) {
                if isSearching {
                    IOSGuideSearchField(query: $query) { isSearching = false; query = "" }
                } else if verticalSizeClass == .regular {
                    // On its side, a phone keeps its height for the channels: the day above them has the same choices.
                    IOSGuidePeriods(selection: $period) { jump = IOSGuideJump(period: $0, count: jump.count + 1) }
                }
                content(actions)
            }
        }
        .background(AppTheme.background)
        .navigationTitle(model.scope.title(lineup: model.lineup))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .scrollEdgeEffectHidden(true, for: .top)
        .toolbar { toolbar }
        .task(id: Search(query: query, scope: model.scope, channels: model.current?.channels.count ?? 0)) { await search() }
        // These pages have no guide of their own.
        .onAppear { if [.whatsOn, .countries].contains(model.scope) { model.scope = .allChannels } }
        // Another page opens at the current time.
        .onChange(of: model.scope) { period = .now }
    }

    @ViewBuilder
    private func content(_ actions: IOSLiveActions) -> some View {
        if let page = model.current, !page.channels.isEmpty {
            let shown = found.flatMap { $0.scope == page.scope ? $0 : nil } ?? page
            if shown.sections.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                // Another page starts from its top, at the current time.
                IOSTimeGuide(page: shown, jump: jump, actions: actions) { period = $0 }.id(page.scope)
            }
        } else if model.isCatchingUp {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.scope == .mine {
            IOSNoFavoritesView { model.scope = .allChannels }.frame(maxHeight: .infinity)
        } else {
            ContentUnavailableView("No Channels", systemImage: "list.bullet")
        }
    }

    private func search() async {
        guard !query.isEmpty, let page = model.current else { found = nil; return }
        // The letters of one word are typed together.
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        let sections = await ChannelSearch.sections(page.sections, matching: query)
        if !Task.isCancelled { found = .init(scope: page.scope, sections: sections) }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Search", systemImage: "magnifyingglass") { isSearching = true }
            let isMine = model.scope == .mine
            Button(isMine ? "All Channels" : "My Channels", systemImage: isMine ? "star.fill" : "star") {
                model.scope = isMine ? .allChannels : .mine
            }
        }
    }
}

/// The parts of the guide to jump to, as far as it is loaded.
private struct IOSGuidePeriods: View {
    @Binding var selection: GuidePeriod
    let jump: (GuidePeriod) -> Void
    @ObservedObject private var store = LiveTVDataStore.shared

    var body: some View {
        let now = Date()
        let periods = GuidePeriod.all(from: now, through: store.epgLoadedThrough ?? now)
        IOSChipBar(values: periods, selection: selection, title: { $0.title(now: now) }) { selection = $0; jump($0) }
            .padding(.bottom, 8)
            // Half past eight has passed, or it is another day.
            .onChange(of: periods) { if !periods.contains(selection) { selection = .now } }
    }
}
