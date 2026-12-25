// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Every film or every series the viewer has, whichever server it is on, as one grid. Television subscriptions stay on
/// a side of their own.
struct IOSAllTitlesView: View {
    let kind: MediaLibrary.LibraryKind
    @EnvironmentObject private var browse: BrowseStore
    @ObservedObject private var iptv = IPTVLibraries.shared
    @ObservedObject private var viewers = ViewerStore.shared
    @ObservedObject private var adults = AdultLock.shared
    @AppStorage("iosAllTitlesOrigin") private var pickedOrigin = TitleOrigin.servers
    @AppStorage("iosAllTitlesSort") private var sort = LibrarySortOption.addedAtDesc
    @StateObject private var model = MergedTitlesModel()
    @State private var loaded: Query?

    private struct Query: Equatable {
        let libraries: [MediaLibrary]
        let sort: LibrarySortOption
        let viewer: String
        var revision = 0
        let shield: Int

        /// The same titles, one of them marked since.
        func isSameList(as other: Query?) -> Bool {
            other?.libraries == libraries && other?.sort == sort && other?.viewer == viewer && other?.shield == shield
        }
    }

    private var origins: [TitleOrigin] { TitleOrigin.allCases.filter { !libraries($0).isEmpty } }
    private var origin: TitleOrigin { origins.contains(pickedOrigin) ? pickedOrigin : origins.first ?? .servers }

    private func libraries(_ origin: TitleOrigin) -> [MediaLibrary] {
        (origin == .iptv ? iptv.libraries : browse.shownLibraries).filter { $0.kind == kind }
    }

    private var query: Query {
        Query(libraries: libraries(origin), sort: sort, viewer: "\(viewers.activeID)", revision: browse.watchStateRevision, shield: adults.shield.hashValue)
    }

    var body: some View {
        ScrollView {
            controls.padding(.horizontal, IOSShelfGeometry.leading).padding(.vertical, 8)
            if model.titles.isEmpty {
                placeholder.frame(maxWidth: .infinity, minHeight: 320)
            } else {
                IOSPlexPosterGrid(items: model.titles, labels: origin == .servers ? browse.labels : nil) { Task { await model.loadMore() } }
                    .padding(.bottom, 24)
            }
        }
        .refreshable { await load(keepingPlace: true) }
        .task(id: query) {
            guard loaded != query else { return }
            await load(keepingPlace: query.isSameList(as: loaded))
        }
    }

    private func load(keepingPlace: Bool) async {
        let query = query
        await model.load(query.libraries, sort: query.sort, keepingPlace: keepingPlace, provider: browse.provider(for:))
        if !Task.isCancelled { loaded = query }
    }

    @ViewBuilder
    private var placeholder: some View {
        if let failure = model.failure {
            IOSPlexErrorView(title: "Couldn't Load Library", message: failure, offersDownloads: true) { await load(keepingPlace: false) }
        } else if loaded == nil || model.isLoading {
            ProgressView()
        } else {
            ContentUnavailableView("No Items", systemImage: "film.stack")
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
