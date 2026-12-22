// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import UIKit

/// The Channels page: favorites, the viewer's lists, then every station by country,
/// then each source's folders. Select plays; a held Select opens the channel's menu.
final class LiveChannelsViewController: SideListPageViewController {

    /// What a row of the list holds.
    private enum Page: Hashable {
        case favorites
        case list(id: String)
        case country(id: String)
        case folder(ChannelFolder)

        var id: String {
            switch self {
            case .favorites: "favorites"
            case .list(let id): "list|\(id)"
            case .country(let id): "country|\(id)"
            case .folder(let folder): "folder|\(folder.sourceId)|\(folder.title)"
            }
        }
    }

    private let store = LiveTVDataStore.shared
    private let lists = ChannelListStore.shared
    private let catalogModel = ChannelCatalogModel()
    private let countryModel = CountryLineupModel()
    private var pages: [String: Page] = [:]
    private var stations: [String: Station] = [:]
    private var cells: UICollectionViewDiffableDataSource<Int, String>!
    private var cancellables = Set<AnyCancellable>()
    private var minuteTimer: Timer?

    private var catalog: ChannelCatalog { catalogModel.catalog }
    private var countries: [CountryLineup.Country] { countryModel.lineup?.countries ?? [] }
    private var favorites: [UnifiedChannel] { store.favorites(in: catalog.channels) }

    init() { super.init(gridLayout: Self.gridLayout(columns: 4, height: StationCell.height)) }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        grid.delegate = self
        grid.register(StationCell.self, forCellWithReuseIdentifier: StationCell.reuseID)
        cells = UICollectionViewDiffableDataSource(collectionView: grid) { [weak self] grid, indexPath, id in
            let cell = grid.dequeueReusableCell(withReuseIdentifier: StationCell.reuseID, for: indexPath) as! StationCell
            if let self, let station = stations[id] { cell.configure(station, program: program(on: station)) }
            return cell
        }
        setMessage(nil, isLoading: true)

        countryModel.start()
        let lineup = Publishers.CombineLatest(catalogModel.$catalog, countryModel.$lineup).map { _ in () }
        let choices = Publishers.CombineLatest(store.$favoriteIds, store.$unfavoritedIds).map { _ in () }
        // Published values change just before they are stored, so this reads them a turn later.
        Publishers.Merge3(lineup, choices, lists.objectWillChange)
            .debounce(for: .milliseconds(100), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.rebuild() }
            .store(in: &cancellables)
        store.$epg
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshPrograms() }
            .store(in: &cancellables)
        store.$isLoadingChannels
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.showState() }
            .store(in: &cancellables)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshPrograms()
        minuteTimer?.invalidate()
        minuteTimer = .scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPrograms() }
        }
        Task {
            await store.elevatePreloadPriority()
            await store.refreshIfStale()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        minuteTimer?.invalidate()
    }

    // MARK: List

    /// The viewer's own channels when there are any, else their country.
    override var initialItemId: String? {
        if !favorites.isEmpty { return Page.favorites.id }
        return countries.first.map { Page.country(id: $0.id).id } ?? super.initialItemId
    }

    private func rebuild() {
        guard countryModel.lineup != nil, !catalog.channels.isEmpty else { return showState() }
        pages = [:]
        let mine = [item(.favorites, String(localized: "Favorites"), .symbol("star.fill"), count: favorites.count)]
            + lists.lists.map { list in
                item(.list(id: list.id), list.name, .symbol("list.star"), count: catalog.channels(withIds: list.channelIds).count)
            }
        let byCountry = countries.map { country in
            item(.country(id: country.id), country.title, country.flag.map { .emoji($0) } ?? .symbol("globe"), count: country.stations.count)
        }
        let folders = catalog.sources.map { source in
            SideListSection(id: source.id, title: source.name, items: source.folders.map { folder in
                item(.folder(folder), folder.title, .symbol("folder"), count: catalog.channels(in: folder).count)
            })
        }
        setSections([SideListSection(id: "mine", items: mine),
                     SideListSection(id: "countries", title: String(localized: "By Country"), items: byCountry)] + folders)
        if let selectedId { showItem(selectedId) }
    }

    private func item(_ page: Page, _ title: String, _ mark: SideListItem.Mark, count: Int) -> SideListItem {
        pages[page.id] = page
        return SideListItem(id: page.id, title: title, mark: mark, detail: count.formatted())
    }

    // MARK: Grid

    override func showItem(_ id: String) {
        guard let page = pages[id] else { return }
        let shown = switch page {
        case .favorites: Self.stations(favorites)
        case .list(let id): Self.stations(catalog.channels(withIds: lists.list(id)?.channelIds ?? []))
        case .country(let id): countries.first { $0.id == id }?.stations ?? []
        case .folder(let folder): Self.stations(catalog.channels(in: folder))
        }
        stations = Dictionary(shown.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(shown.map(\.id).filter { seen.insert($0).inserted })
        cells.apply(snapshot, animatingDifferences: false)
        refreshPrograms()
        showState()
    }

    /// A folder or a list shows each channel as it is, copies included.
    private static func stations(_ channels: [UnifiedChannel]) -> [Station] {
        channels.map { Station(id: $0.id, name: $0.name, copies: [$0], logos: [$0.logoURL].compactMap(\.self)) }
    }

    /// Copies of one station do not all have a guide.
    private func program(on station: Station) -> UnifiedProgram? {
        station.copies.lazy.compactMap(store.getCurrentProgram).first
    }

    private func refreshPrograms() {
        for case let cell as StationCell in grid.visibleCells {
            guard let station = station(at: grid.indexPath(for: cell)) else { continue }
            cell.configure(station, program: program(on: station))
        }
    }

    private func station(at indexPath: IndexPath?) -> Station? {
        indexPath.flatMap(cells.itemIdentifier).flatMap { stations[$0] }
    }

    private func showState() {
        guard !catalog.channels.isEmpty else {
            let isLoading = store.isLoadingChannels || !store.channels.isEmpty
            return setMessage(isLoading ? nil : store.channelsError ?? String(localized: "Your Live TV sources returned no channels."),
                              isLoading: isLoading)
        }
        guard stations.isEmpty, selectedId != nil else { return setMessage(nil) }
        setMessage(selectedId == Page.favorites.id
            ? String(localized: "No favorites yet. Hold Select on a channel to add it here.")
            : String(localized: "None of these channels is in your sources right now."))
    }

    // MARK: Actions

    override func gridItemHeld(at indexPath: IndexPath, frame: CGRect?) {
        guard let station = station(at: indexPath) else { return }
        LiveProgramMenu.present(
            program: program(on: station), channel: station.channel, from: self, sourceFrame: frame,
            onWatch: { [weak self] in self?.play($0) },
            onMultiview: { [weak self] channel in
                if let self { LivePlayerPresenter.openMultiview(adding: channel, from: self) }
            })
    }

    private func play(_ channel: UnifiedChannel) { LivePlayerPresenter.play(channel, from: self) }
}

extension LiveChannelsViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        if let station = station(at: indexPath) { play(station.channel) }
    }
}
