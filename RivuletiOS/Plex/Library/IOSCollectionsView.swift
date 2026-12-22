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
    @State private var revision = 0
    @State private var isSyncing = false

    var body: some View {
        Group {
            if let collections, !collections.isEmpty || !sagas.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 30) {
                        if !collections.platforms.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                shelf(String(localized: "Streaming Services"), collections.platforms)
                                // TMDB asks for JustWatch to be named wherever its data shows.
                                if browse.catalog.guide != nil {
                                    Text("Availability by JustWatch").font(.caption).foregroundStyle(.secondary)
                                        .padding(.horizontal, IOSShelfGeometry.leading)
                                }
                            }
                        }
                        shelf(String(localized: "Moods"), collections.moods)
                        shelf(String(localized: "Awards"), collections.awards)
                        people(String(localized: "Directors"), collections.directors)
                        people(String(localized: "Writers"), collections.writers)
                        people(String(localized: "Actors"), collections.actors)
                        sagaShelf
                        shelf(String(localized: "Studios"), collections.studios)
                        shelf(String(localized: "Genres"), collections.genres)
                        shelf(String(localized: "Countries"), collections.countries)
                        shelf(String(localized: "Decades"), collections.decades)
                    }
                    .padding(.bottom, 24)
                }
                .refreshable { await browse.refresh() }
            } else if collections == nil || isSyncing {
                ProgressView("Reading your libraries…")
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
        .onReceive(browse.catalog.$revision) { revision = $0 }
        .onReceive(browse.catalog.$isSyncing) { isSyncing = $0 }
        .task(id: Inputs(revision: revision, hidden: browse.hiddenSidebarLibraries)) {
            collections = await browse.smartCollections()
            browse.catalog.updateStreaming()
        }
        .task(id: browse.shownLibraries) { sagas = await browse.serverCollections() }
    }

    private struct Inputs: Equatable {
        let revision: Int
        let hidden: Set<String>
    }

    @ViewBuilder
    private func shelf(_ title: String, _ collections: [SmartCollection]) -> some View {
        if !collections.isEmpty {
            IOSShelfRow(kind: .landscape, items: collections) {
                IOSPlexShelfHeader(title: title)
            } tile: { collection, width in
                NavigationLink(value: IOSCollectionRoute.smart(collection)) { IOSCollectionCard(collection: collection, width: width) }
                    .buttonStyle(.plain)
            }
        }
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
    case smart(SmartCollection)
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
        case .smart(let collection): collection.title
        case .server(let item): item.title
        }
    }

    private func load() async {
        switch route {
        case .smart(let collection):
            items = await browse.smartCollections().collection(collection.kind)?.items ?? collection.items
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

/// A collection's name over its cover.
private struct IOSCollectionCard: View {
    let collection: SmartCollection
    let width: CGFloat
    @EnvironmentObject private var browse: BrowseStore
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let height = width * 9 / 16
        IOSPlexImage(url: artwork(width: Int(width * displayScale), height: Int(height * displayScale)))
            .frame(width: width, height: height)
            .overlay(Color.black.opacity(0.45))
            .overlay {
                Text(verbatim: collection.title)
                    .font(.title3.bold())
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(8)
            }
            .overlay(alignment: .bottomTrailing) {
                Text(collection.items.count, format: .number)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(8)
            }
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            .tileHover(cornerRadius: 10)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: collection.title))
            .accessibilityValue("\(collection.items.count) items")
    }

    private func artwork(width: Int, height: Int) -> URL? {
        guard let cover = collection.cover else { return nil }
        // A poster is asked at its own shape, which the card crops: fitted to the card's it would come back tiny.
        return cover.artwork.backdrop == nil
            ? browse.artworkURL(for: cover, kind: .poster, width: width, height: width * 3 / 2)
            : browse.artworkURL(for: cover, kind: .backdrop, width: width, height: height)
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
