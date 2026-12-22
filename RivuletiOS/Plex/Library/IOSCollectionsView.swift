// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The collections the libraries make by themselves (`SmartCollections`): by streaming service,
/// mood, award, person, studio, genre, country and decade, with the servers' own (sagas). A Library tab row and an iPad sidebar tab.
struct IOSCollectionsView: View {
    /// Only a tab root shows the avatar; the page beside the Library list does not.
    var showsAccount = false
    @EnvironmentObject private var browse: BrowseStore
    /// Nil until the first load lands.
    @State private var collections: SmartCollections?
    @State private var sagas: [MediaItem] = []
    @State private var isSyncing = false
    @State private var isUnfinished = false

    var body: some View {
        Group {
            if let collections, !collections.isEmpty || !sagas.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 30) {
                        IOSCatalogProgress()
                        IOSStreamingShelf(platforms: collections.platforms)
                        IOSCollectionShelf(title: String(localized: "Moods"), collections: collections.moods)
                        IOSCollectionShelf(title: String(localized: "Awards"), collections: collections.awards)
                        people(String(localized: "Directors"), collections.directors)
                        people(String(localized: "Writers"), collections.writers)
                        people(String(localized: "Actors"), collections.actors)
                        sagaShelf
                        IOSCollectionShelf(title: String(localized: "Studios"), collections: collections.studios)
                        IOSCollectionShelf(title: String(localized: "Genres"), collections: collections.genres)
                        IOSCollectionShelf(title: String(localized: "Countries"), collections: collections.countries)
                        IOSCollectionShelf(title: String(localized: "Decades"), collections: collections.decades)
                    }
                    .padding(.bottom, 24)
                }
                .refreshable { await browse.refresh() }
            } else if collections == nil || isSyncing {
                VStack(spacing: 16) {
                    ProgressView("Reading your libraries…")
                    IOSCatalogProgress()
                }
            } else if isUnfinished {
                IOSPlexErrorView(title: "Couldn't Read Your Libraries", message: String(localized: "The server did not answer in time.")) {
                    await browse.refresh()
                }
            } else {
                ContentUnavailableView("No Collections", systemImage: "square.stack",
                                       description: Text("Collections appear here once your libraries hold a few titles."))
            }
        }
        .navigationTitle("Collections")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if showsAccount { IOSAccountToolbarItem() }
        }
        .onReceive(browse.catalog.$isSyncing) { isSyncing = $0 }
        .onReceive(browse.catalog.$unfinished) { isUnfinished = !$0.isEmpty }
        .loadsSmartCollections(into: $collections)
        .task(id: browse.shownLibraries) { sagas = await browse.serverCollections() }
    }

    @ViewBuilder
    private func people(_ title: String, _ people: [PersonCollection]) -> some View {
        if !people.isEmpty {
            IOSShelfRow(kind: .person, items: people) {
                IOSPlexShelfHeader(title: title)
            } tile: { entry, width in
                NavigationLink(value: entry.person) { IOSPersonCollectionCard(entry: entry, width: width) }
                    .buttonStyle(.plain)
            }
        }
    }

    /// The servers' collections, where a saga lives (Plex collections, Jellyfin and Emby box sets).
    @ViewBuilder
    private var sagaShelf: some View {
        if !sagas.isEmpty {
            IOSShelfRow(kind: .poster, items: sagas) {
                IOSPlexShelfHeader(title: String(localized: "Sagas"))
            } tile: { saga, width in
                NavigationLink(value: IOSCollectionRoute.server(saga)) { IOSSagaCard(saga: saga, width: width) }
                    .buttonStyle(.plain)
            }
        }
    }
}

/// What a collection card opens.
enum IOSCollectionRoute: Hashable {
    /// The page of all the collections.
    case all
    case smart(SmartCollection.Kind)
    /// A collection kept by its server, whose titles are read when it opens.
    case server(MediaItem)
}

/// One collection's titles.
struct IOSCollectionPage: View {
    let route: IOSCollectionRoute
    @EnvironmentObject private var browse: BrowseStore
    @State private var items: [MediaItem]?
    @State private var error: String?

    var body: some View {
        Group {
            if let items {
                ScrollView { IOSPlexPosterGrid(items: items, loadMore: nil).padding(.bottom, 24) }
            } else if let error {
                IOSPlexErrorView(title: "Couldn't Load", message: error) { await load() }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.large)
        .task(id: browse.watchStateRevision) { await load() }
    }

    private var title: String {
        switch route {
        case .all: String(localized: "Collections")
        case .smart(let kind): kind.title
        case .server(let item): item.title
        }
    }

    private func load() async {
        switch route {
        case .all: break
        case .smart(let kind):
            // A kind that lost its titles keeps showing the last ones.
            items = await browse.smartCollections().collection(kind)?.items ?? items ?? []
        case .server(let item):
            do {
                items = try await browse.provider(for: item.ref).collectionItems(item.ref)
                error = nil
            } catch let error where isCancellationError(error) {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// A server collection's poster, or its first title's when the server made none.
private struct IOSSagaCard: View {
    let saga: MediaItem
    let width: CGFloat
    @EnvironmentObject private var browse: BrowseStore
    @State private var borrowed: MediaArtwork?

    var body: some View {
        IOSPlexPosterCard(item: pictured, width: width)
            .task(id: saga.ref) {
                guard saga.artwork.poster == nil, let provider = browse.provider(for: saga.ref.providerID) else { return }
                borrowed = try? await provider.collectionItems(saga.ref).first { $0.artwork.poster != nil }?.artwork
            }
    }

    private var pictured: MediaItem {
        guard let borrowed else { return saga }
        var item = saga
        item.artwork = borrowed
        return item
    }
}

/// A person's photo, name and number of titles.
private struct IOSPersonCollectionCard: View {
    let entry: PersonCollection
    let width: CGFloat
    @EnvironmentObject private var browse: BrowseStore
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let pixels = Int((width * displayScale).rounded(.up))
        VStack(spacing: 6) {
            IOSPlexImage(url: browse.imageURL(entry.person.imageURL, providerID: entry.person.providerID ?? "", width: pixels, height: pixels))
                .overlay {
                    if entry.person.imageURL == nil {
                        Image(systemName: "person.fill").font(.largeTitle).foregroundStyle(.secondary)
                    }
                }
                .frame(width: width, height: width)
                .clipShape(Circle())
            Text(verbatim: entry.person.name).font(.footnote.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center)
            Text("\(entry.titleCount) items").font(.caption).foregroundStyle(.secondary)
        }
        .frame(width: width)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
