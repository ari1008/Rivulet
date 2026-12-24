// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import UIKit

/// The Channels page: favorites, the viewer's lists, then every station by country,
/// then each source's folders. Select plays; a held Select opens the channel's menu.
/// Opened to fill a list, it shows every channel and Select puts one in the list or takes it out.
final class LiveChannelsViewController: SideListPageViewController {

    /// What a row of the list holds.
    private enum Page: Hashable {
        case search
        case favorites
        case list(id: String)
        case newList
        case country(id: String)
        case folder(ChannelFolder)

        var id: String {
            switch self {
            case .search: "search"
            case .favorites: "favorites"
            case .newList: "newList"
            case .list(let id): "list|\(id)"
            case .country(let id): "country|\(id)"
            case .folder(let folder): "folder|\(folder.sourceId)|\(folder.title)"
            }
        }
    }

    /// The tile after a list's channels.
    private static let editId = "edit"
    private static let resultLimit = 200

    private let store = LiveTVDataStore.shared
    private let lists = ChannelListStore.shared
    private let catalogModel = ChannelCatalogModel()
    private let countryModel = CountryLineupModel()
    /// The list being filled; nil on the page of the sidebar.
    private let filledListId: String?
    /// Made a moment ago, and to be opened once it has its row.
    private var newListId: String?
    /// The list being filled over this page, to come back to.
    private var leftForListId: String?
    private var query = ""
    private var pages: [String: Page] = [:]
    private var stations: [String: Station] = [:]
    private var cells: UICollectionViewDiffableDataSource<Int, String>!
    private var cancellables = Set<AnyCancellable>()
    private var minuteTimer: Timer?

    private var catalog: ChannelCatalog { catalogModel.catalog }
    private var countries: [CountryLineup.Country] { countryModel.lineup?.countries ?? [] }
    private var favorites: [UnifiedChannel] { store.favorites(in: catalog.channels) }

    init(filling listId: String? = nil) {
        filledListId = listId
        super.init(gridLayout: Self.gridLayout(columns: 4, height: StationCell.height))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        grid.register(StationCell.self, forCellWithReuseIdentifier: StationCell.reuseID)
        cells = UICollectionViewDiffableDataSource(collectionView: grid) { [weak self] grid, indexPath, id in
            let cell = grid.dequeueReusableCell(withReuseIdentifier: StationCell.reuseID, for: indexPath) as! StationCell
            if let self, let station = stations[id] {
                configure(cell, with: station)
            } else {
                cell.configure(title: String(localized: "Edit List"), symbol: "slider.horizontal.3")
            }
            return cell
        }
        setMessage(nil, isLoading: true)
        if filledListId != nil { setUpFillingTitle() }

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

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Rows were added meanwhile, so the cell that had focus is another row now.
        if let id = leftForListId { openRow(Page.list(id: id).id) }
        leftForListId = nil
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        minuteTimer?.invalidate()
    }

    // MARK: List

    /// The viewer's own channels when there are any, else their country.
    override var initialItemId: String? {
        if filledListId != nil { return countries.first.map { Page.country(id: $0.id).id } ?? super.initialItemId }
        if !favorites.isEmpty { return Page.favorites.id }
        return countries.first.map { Page.country(id: $0.id).id } ?? super.initialItemId
    }

    private func rebuild() {
        guard countryModel.lineup != nil, !catalog.channels.isEmpty else { return showState() }
        pages = [:]
        let mine = filledListId.map(rowsToFill) ?? ownRows()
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
        openNewList()
    }

    private func ownRows() -> [SideListItem] {
        [item(.favorites, String(localized: "Favorites"), .symbol("star.fill"), count: favorites.count)]
            + lists.lists.map(item)
            + [item(.newList, String(localized: "New List…"), .symbol("plus"))]
    }

    private func rowsToFill(_ listId: String) -> [SideListItem] {
        [item(.search, String(localized: "Search"), .symbol("magnifyingglass"))] + [lists.list(listId)].compactMap(\.self).map(item)
    }

    private func item(_ list: ChannelList) -> SideListItem {
        item(.list(id: list.id), list.name, .symbol("list.star"), count: catalog.channels(withIds: list.channelIds).count)
    }

    private func item(_ page: Page, _ title: String, _ mark: SideListItem.Mark, count: Int? = nil) -> SideListItem {
        pages[page.id] = page
        return SideListItem(id: page.id, title: title, mark: mark, detail: count?.formatted())
    }

    override func rowSelected(_ id: String) -> Bool {
        switch pages[id] {
        case .newList:
            ChannelListMenu.makeList(from: self) { [weak self] list in
                self?.newListId = list.id
                self?.rebuild()
            }
        case .search:
            present(TextEntryViewController(title: String(localized: "Search"), fieldName: String(localized: "Add Channels"),
                                            initialText: query, onCommit: { [weak self] in self?.search($0) }), animated: true)
        default: return false
        }
        return true
    }

    /// A list just made has nothing in it yet: its row opens, and the channels to choose from over it.
    private func openNewList() {
        guard let list = newListId.flatMap(lists.list) else { return }
        newListId = nil
        openRow(Page.list(id: list.id).id)
        fill(list)
    }

    /// Opens every channel, to choose those of `list`.
    private func fill(_ list: ChannelList) {
        leftForListId = list.id
        let picker = LiveChannelsViewController(filling: list.id)
        picker.modalPresentationStyle = .fullScreen
        present(picker, animated: true)
    }

    private func search(_ text: String) {
        query = text.trimmingCharacters(in: .whitespaces)
        showItem(Page.search.id)
    }

    // MARK: Grid

    override func showItem(_ id: String) {
        guard let page = pages[id] else { return }
        let shown: [Station] = switch page {
        case .newList: []
        case .search: Self.stations(Array(catalog.channels.lazy.filter { [query] in $0.name.localizedStandardContains(query) }.prefix(Self.resultLimit)))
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
        if case .list = page, filledListId == nil { snapshot.appendItems([Self.editId]) }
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
            configure(cell, with: station)
        }
    }

    private func configure(_ cell: StationCell, with station: Station) {
        store.channelAppeared(station.channel)
        cell.configure(station, program: program(on: station), isChecked: filledListId.map { lists.holds(station, in: $0) } ?? false)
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
        guard stations.isEmpty, let page = selectedId.flatMap({ pages[$0] }) else { return setMessage(nil) }
        setMessage(emptyMessage(for: page))
    }

    private func emptyMessage(for page: Page) -> String {
        switch page {
        case .favorites: String(localized: "No favorites yet. Hold Select on a channel to add it here.")
        case .newList: String(localized: "Select to name a list, then choose its channels.")
        case .search: query.isEmpty ? String(localized: "Select to look for a channel by its name.") : String(localized: "No Channels")
        case .list(let id) where lists.list(id)?.channelIds.isEmpty == true: String(localized: "This list has no channel yet.")
        case .list, .country, .folder: String(localized: "None of these channels is in your sources right now.")
        }
    }

    // MARK: Actions

    override func gridItemHeld(at indexPath: IndexPath, frame: CGRect?) {
        guard filledListId == nil, let station = station(at: indexPath) else { return }
        LiveProgramMenu.present(
            program: program(on: station), channel: station.channel, from: self, sourceFrame: frame,
            onWatch: { [weak self] in self?.play($0) },
            onMultiview: { [weak self] channel in
                if let self { LivePlayerPresenter.openMultiview(adding: channel, from: self) }
            })
    }

    private func play(_ channel: UnifiedChannel) { LivePlayerPresenter.play(channel, from: self) }

    override func gridItemSelected(at indexPath: IndexPath) {
        if let station = station(at: indexPath) {
            if let filledListId { lists.toggle(station, in: filledListId) } else { play(station.channel) }
        } else if case .list(let id) = selectedId.flatMap({ pages[$0] }), let list = lists.list(id) {
            ChannelListMenu.present(for: list, sourceFrame: frameInWindow(of: indexPath), from: self) { [weak self] in self?.fill(list) }
        }
    }

    private func setUpFillingTitle() {
        let title = UILabel()
        title.font = .systemFont(ofSize: 38, weight: .bold)
        title.textColor = .white
        title.text = String(localized: "Select the channels of “\(filledListId.flatMap(lists.list)?.name ?? "")”")
        title.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(title)
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: MediaRowMetrics.rowLeading),
            title.bottomAnchor.constraint(equalTo: view.topAnchor, constant: Metrics.top - 20),
        ])
    }
}
