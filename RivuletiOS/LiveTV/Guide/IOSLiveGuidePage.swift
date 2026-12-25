// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// How the guide lays out its channels.
enum IOSGuideStyle: String {
    /// One channel per column, with pictures.
    case columns
    /// One channel per line, along the hours.
    case time
}

/// The guide of the page it was opened from.
struct IOSLiveGuidePage: View {
    @ObservedObject var model: LiveTVPageModel
    @AppStorage("iosGuideStyle") private var style = IOSGuideStyle.columns
    @State private var period = GuidePeriod.now
    @State private var jumpToken = 0
    @State private var isSearching = false
    @State private var query = ""
    /// The channels the query matches; nil without one.
    @State private var found: Found?

    /// What was searched, so that another page or query makes it stale.
    private struct Search: Equatable {
        let query: String
        let scope: LiveTVScope
        let channels: Int
    }
    private struct Found {
        let scope: LiveTVScope
        let sections: [ChannelSection]
    }

    var body: some View {
        IOSLiveActionHost(channels: model.current?.channels ?? []) { actions in
            VStack(spacing: 0) {
                if isSearching {
                    IOSGuideSearchField(query: $query) { isSearching = false; query = "" }
                } else if style == .columns {
                    IOSGuidePeriods(selection: $period)
                }
                content(actions)
            }
        }
        .background(AppTheme.background)
        .navigationTitle(IOSLiveScopeTitle.of(model.scope, lineup: model.lineup))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .scrollEdgeEffectHidden(true, for: .top)
        .toolbar { toolbar }
        .task(id: Search(query: query, scope: model.scope, channels: model.current?.channels.count ?? 0)) { await search() }
        // These pages have no guide of their own.
        .onAppear { if [.whatsOn, .countries].contains(model.scope) { model.scope = .allChannels } }
    }

    @ViewBuilder
    private func content(_ actions: IOSLiveActions) -> some View {
        if let page = model.current, !page.channels.isEmpty {
            let sections = found.flatMap { $0.scope == page.scope ? $0.sections : nil } ?? page.sections
            if sections.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                // Another page starts from its top, at the current time.
                guide(sections, actions).id(page.scope)
            }
        } else if model.isCatchingUp {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.scope == .mine {
            IOSNoFavoritesView { model.scope = .allChannels }.frame(maxHeight: .infinity)
        } else {
            ContentUnavailableView("No Channels", systemImage: "list.bullet")
        }
    }

    @ViewBuilder
    private func guide(_ sections: [ChannelSection], _ actions: IOSLiveActions) -> some View {
        switch style {
        case .columns: IOSGuideColumns(sections: sections, period: period, actions: actions)
        case .time: IOSTimeGuide(sections: sections, jumpToken: jumpToken, actions: actions)
        }
    }

    private func search() async {
        guard !query.isEmpty, let page = model.current else { found = nil; return }
        // The letters of one word are typed together.
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        let sections = await ChannelSearch.sections(page.sections, matching: query)
        if !Task.isCancelled { found = Found(scope: page.scope, sections: sections) }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if style == .time {
                Button("Jump to Now", systemImage: "clock") { jumpToken += 1 }
            }
            Button("Search", systemImage: "magnifyingglass") { isSearching = true }
            let isMine = model.scope == .mine
            Button(isMine ? "All Channels" : "My Channels", systemImage: isMine ? "star.fill" : "star") {
                model.scope = isMine ? .allChannels : .mine
            }
            Button(style == .columns ? "Guide by Time" : "Guide in Columns",
                   systemImage: style == .columns ? "calendar.day.timeline.left" : "rectangle.split.3x1") {
                style = style == .columns ? .time : .columns
            }
        }
    }
}

/// The parts of the guide to jump to, as far as it is loaded.
private struct IOSGuidePeriods: View {
    @Binding var selection: GuidePeriod
    @ObservedObject private var store = LiveTVDataStore.shared

    var body: some View {
        let now = Date()
        let periods = GuidePeriod.all(from: now, through: store.epgLoadedThrough ?? now)
        IOSChipBar(values: periods, selection: selection, title: { $0.title(now: now) }) { selection = $0 }
            .padding(.bottom, 8)
            // Half past eight has passed, or it is another day.
            .onChange(of: periods) { if !periods.contains(selection) { selection = .now } }
    }
}

enum IOSLiveScopeTitle {
    @MainActor
    static func of(_ scope: LiveTVScope, lineup: CountryLineup?) -> String {
        switch scope {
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
