// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import UIKit

/// The collections the libraries make by themselves (`SmartCollections`), each a row of the list
/// with its titles in the grid: by streaming service, person, saga, mood, award, genre, decade, studio and country.
final class CollectionsViewController: SideListPageViewController {

    /// What a row of the list holds.
    private enum Page {
        case titles(SmartCollection)
        case people([PersonCollection])
        case sagas
    }

    /// What a cell opens.
    private enum Tile {
        case title(MediaItem)
        case person(PersonCollection)
        case saga(MediaItem)
    }

    private let device = DeviceCatalog.shared
    private var collections: SmartCollections?
    private var sagas: [MediaItem] = []
    /// Posters of the sagas the server made none for, each its first title's.
    private var borrowedPosters: [MediaItemRef: URL] = [:]
    private var pages: [String: Page] = [:]
    private var tiles: [String: Tile] = [:]
    private var cells: UICollectionViewDiffableDataSource<Int, String>!
    private var catalogObserver: AnyCancellable?
    private var loading: Task<Void, Never>?

    init() { super.init(gridLayout: Self.gridLayout(columns: 5, height: PosterGridCell.height)) }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        grid.register(PosterGridCell.self, forCellWithReuseIdentifier: PosterGridCell.reuseID)
        cells = UICollectionViewDiffableDataSource(collectionView: grid) { [weak self] grid, indexPath, id in
            let cell = grid.dequeueReusableCell(withReuseIdentifier: PosterGridCell.reuseID, for: indexPath) as! PosterGridCell
            if let self, let tile = tiles[id] { cell.configure(content(of: tile)) }
            return cell
        }
        showState()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let catalog = device.catalog
        catalogObserver = catalog.$revision.map { _ in }
            .merge(with: catalog.$isSyncing.map { _ in }, catalog.$progress.map { _ in })
            .throttle(for: .seconds(1), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] in self?.reload() }
        Task {
            sagas = await device.serverCollections()
            setPages()
            await borrowPosters()
        }
        catalog.updateStreaming()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        catalogObserver = nil
    }

    private func reload() {
        loading?.cancel()
        loading = Task {
            let found = await device.smartCollections()
            guard !Task.isCancelled else { return }
            collections = found
            setPages()
        }
    }

    // MARK: List

    private func setPages() {
        guard let collections else { return showState() }
        pages = [:]
        setSections([
            section("streaming", String(localized: "Streaming Services"), "play.tv", collections.platforms),
            SideListSection(id: "people", title: String(localized: "People and Sagas"), items: [
                item("directors", String(localized: "Directors"), "megaphone", .people(collections.directors), count: collections.directors.count),
                item("actors", String(localized: "Actors"), "person.2", .people(collections.actors), count: collections.actors.count),
                item("writers", String(localized: "Writers"), "pencil", .people(collections.writers), count: collections.writers.count),
                item("sagas", String(localized: "Sagas"), "square.stack", .sagas, count: sagas.count),
            ].compactMap(\.self)),
            section("moods", String(localized: "Moods"), "sparkles", collections.moods),
            section("awards", String(localized: "Awards"), "trophy", collections.awards),
            section("genres", String(localized: "Genres"), "theatermasks", collections.genres),
            section("decades", String(localized: "Decades"), "calendar", collections.decades),
            section("studios", String(localized: "Studios"), "building.2", collections.studios),
            section("countries", String(localized: "Countries"), "globe", collections.countries),
        ])
        showTiles()
    }

    private func section(_ id: String, _ title: String, _ symbol: String, _ collections: [SmartCollection]) -> SideListSection {
        SideListSection(id: id, title: title, items: collections.compactMap { collection in
            item("\(id)|\(collection.kind)", collection.title, symbol, .titles(collection), count: collection.count)
        })
    }

    private func item(_ id: String, _ title: String, _ symbol: String, _ page: Page, count: Int) -> SideListItem? {
        guard count > 0 else { return nil }
        pages[id] = page
        return SideListItem(id: id, title: title, mark: .symbol(symbol), detail: count.formatted())
    }

    override func showItem(_ id: String) { showTiles() }

    // MARK: Grid

    private func showTiles() {
        let shown: [(id: String, tile: Tile)] = switch selectedId.flatMap({ pages[$0] }) {
        case .titles(let collection): collection.items.map { (id($0.ref), .title($0)) }
        case .people(let people): people.map { ("\($0.person.providerID ?? "")|\($0.person.id)", .person($0)) }
        case .sagas: sagas.map { (id($0.ref), .saga($0)) }
        case nil: []
        }
        tiles = Dictionary(shown, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(shown.map(\.id).filter { seen.insert($0).inserted })
        guard snapshot.itemIdentifiers != cells.snapshot().itemIdentifiers else { return showState() }
        cells.apply(snapshot, animatingDifferences: false)
        showState()
    }

    private func id(_ ref: MediaItemRef) -> String { "\(ref.providerID)|\(ref.itemID)" }

    private func content(of tile: Tile) -> PosterGridCell.Content {
        switch tile {
        case .title(let item):
            .init(title: item.title, caption: item.year.map(String.init), poster: item.artwork.poster)
        case .person(let entry):
            .init(title: entry.person.name, caption: String(localized: "\(entry.titleCount) items"), poster: entry.person.imageURL)
        case .saga(let item):
            .init(title: item.title, poster: item.artwork.poster ?? borrowedPosters[item.ref])
        }
    }

    private func borrowPosters() async {
        for saga in sagas where saga.artwork.poster == nil && borrowedPosters[saga.ref] == nil {
            guard let provider = MediaProviderRegistry.shared.provider(for: saga.ref.providerID),
                  let poster = (try? await provider.collectionItems(saga.ref))?.lazy.compactMap(\.artwork.poster).first else { continue }
            borrowedPosters[saga.ref] = poster
            var snapshot = cells.snapshot()
            guard snapshot.itemIdentifiers.contains(id(saga.ref)) else { continue }
            snapshot.reconfigureItems([id(saga.ref)])
            await cells.apply(snapshot, animatingDifferences: false)
        }
    }

    /// While the libraries are read for the first time, or when they make nothing.
    private func showState() {
        guard tiles.isEmpty else { return setMessage(nil) }
        if let progress = device.catalog.progress, progress.total > 0 {
            setMessage(String(localized: "\(progress.library): \(progress.read) of \(progress.total) titles read"))
        } else if collections == nil || device.catalog.isSyncing {
            setMessage(nil, isLoading: true)
        } else {
            setMessage(String(localized: "Collections appear here once your libraries hold a few titles."))
        }
    }

    // MARK: Actions

    override func gridItemSelected(at indexPath: IndexPath) {
        switch cells.itemIdentifier(for: indexPath).flatMap({ tiles[$0] }) {
        case .title(let item): showDetail(item)
        case .saga(let item): PlexHomeViewController.openCollectionIfNeeded(item, from: self)
        case .person(let entry):
            let page = PersonDetailViewController(person: entry.person)
            page.onSelectItem = { [weak self] in self?.showDetail($0) }
            present(page, animated: true)
        case nil: break
        }
    }

    /// Starts a title at once, as on Home; anything else opens.
    override func gridItemPlayed(at indexPath: IndexPath) {
        guard case .title(let item) = cells.itemIdentifier(for: indexPath).flatMap({ tiles[$0] }) else {
            return gridItemSelected(at: indexPath)
        }
        Task {
            var target: MediaItem?
            if item.kind == .show, let provider = MediaProviderRegistry.shared.provider(for: item.ref.providerID) {
                target = await EpisodePicker.resolvePlayTarget(for: item, provider: provider)
            }
            guard presentedViewController == nil, view.window != nil else { return }
            ProviderPlayer.play(target ?? item, fromBeginning: false, from: self, onDismiss: nil)
        }
    }

    private func showDetail(_ item: MediaItem) {
        var top: UIViewController = self
        while let presented = top.presentedViewController { top = presented }
        top.present(PreviewCarouselViewController(items: [item], selectedIndex: 0, sourceFrame: .zero, sourceTarget: nil,
                                                  standaloneDetail: true, onDismiss: { _ in }), animated: true)
    }
}
