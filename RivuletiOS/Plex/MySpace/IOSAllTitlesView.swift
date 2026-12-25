// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Every film or every series the viewer has, whichever server it is on, as one grid. Television subscriptions stay on
/// a side of their own.
struct IOSAllTitlesView: View {
    let kind: MediaLibrary.LibraryKind
    @EnvironmentObject private var browse: BrowseStore

    var body: some View { IOSAllTitlesList(kind: kind, model: kind == .movies ? browse.films : browse.series) }
}

private struct IOSAllTitlesList: View {
    let kind: MediaLibrary.LibraryKind
    @ObservedObject var model: MergedTitlesModel
    @EnvironmentObject private var browse: BrowseStore
    @ObservedObject private var iptv = IPTVLibraries.shared
    @ObservedObject private var viewers = ViewerStore.shared
    @ObservedObject private var adults = AdultLock.shared
    @AppStorage("iosAllTitlesOrigin") private var pickedOrigin = TitleOrigin.servers
    @AppStorage("iosAllTitlesSort") private var sort = LibrarySortOption.addedAtDesc

    private var origins: [TitleOrigin] { TitleOrigin.allCases.filter { !libraries($0).isEmpty } }
    private var origin: TitleOrigin { origins.contains(pickedOrigin) ? pickedOrigin : origins.first ?? .servers }

    private func libraries(_ origin: TitleOrigin) -> [MediaLibrary] {
        (origin == .iptv ? iptv.libraries : browse.shownLibraries).filter { $0.kind == kind }
    }

    private var request: MergedTitlesModel.Request { browse.titleList(libraries(origin), sort: sort, shield: adults.shield) }

    var body: some View {
        ScrollView {
            controls.padding(.horizontal, IOSShelfGeometry.leading).padding(.vertical, 8)
            if model.titles.isEmpty {
                placeholder.frame(maxWidth: .infinity, minHeight: 320)
            } else {
                IOSPlexPosterGrid(items: model.titles, labels: origin == .servers ? browse.labels : nil, loadMore: model.loadMore)
                    .padding(.bottom, 24)
            }
        }
        .refreshable { await model.refresh() }
        // Before the first frame, so that a list kept on the device is on it.
        .onAppear(perform: show)
        .onChange(of: request, show)
    }

    private func show() { model.show(request, catalog: browse.catalog, provider: browse.provider(for:)) }

    @ViewBuilder
    private var placeholder: some View {
        switch model.state {
        case .loading, .titles: ProgressView()
        case .failed(let reason): IOSPlexErrorView(title: "Couldn't Load Library", message: reason, offersDownloads: true) { await model.refresh() }
        case .empty: ContentUnavailableView("No Items", systemImage: "film.stack")
        }
    }

    // MARK: Controls

    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { row(namesCategories: true) }
            HStack(spacing: 16) { row(namesCategories: false) }
            VStack(alignment: .leading) {
                if origins.count > 1 { originPicker }
                HStack(spacing: 16) { categories(isNamed: true); sortMenu }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func row(namesCategories: Bool) -> some View {
        if origins.count > 1 { originPicker }
        Spacer(minLength: 0)
        categories(isNamed: namesCategories)
        sortMenu
    }

    /// A subscription's own folders, on its side only.
    @ViewBuilder
    private func categories(isNamed: Bool) -> some View {
        if origin == .iptv {
            NavigationLink(value: IOSLibraryRoute(selection: .iptv)) {
                Label("Categories", systemImage: "folder").labelStyle(IOSQuietLabelStyle(isNamed: isNamed))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Categories")
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort By", selection: $sort) {
                ForEach(MergedTitles.sorts, id: \.self) { Text($0.displayName).tag($0) }
            }
        } label: {
            Label(sort.displayName, systemImage: "line.3.horizontal.decrease").labelStyle(IOSQuietLabelStyle())
        }
        .accessibilityLabel("Sort By")
        .accessibilityValue(sort.displayName)
    }

    private var originPicker: some View {
        IOSSegments(values: origins, selection: origin) { origin in
            origin.title(servers: browse.allProviders.filter { provider in libraries(.servers).contains { $0.providerID == provider.id } }.map(\.kind))
        } select: { pickedOrigin = $0 }
    }
}

/// A control without a shape of its own, still a finger high.
private struct IOSQuietLabelStyle: LabelStyle {
    var isNamed = true

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
            if isNamed { configuration.title }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(AppTheme.text)
        .lineLimit(1)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(.rect)
    }
}

/// The same grid as a page of its own, opened from Home's chips.
struct IOSAllTitlesPage: View {
    let kind: MediaLibrary.LibraryKind

    var body: some View {
        IOSAllTitlesView(kind: kind)
            .background(AppTheme.background)
            .navigationTitle(kind == .movies ? "Movies" : "TV Shows")
            .navigationBarTitleDisplayMode(.inline)
            .libraryRoutes()
    }
}
