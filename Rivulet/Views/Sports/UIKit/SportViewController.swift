// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import UIKit

/// The Sport page: a day of matches, the followed teams on top, then one block per competition.
/// Select on a live match plays its channel; on any other, and when held, it opens the match's menu.
final class SportViewController: SideListPageViewController {

    /// What a row of the list shows.
    private enum Page: Hashable {
        case day(Date)
        /// One sport's matches today.
        case sport(Sport)

        var id: String {
            switch self {
            case .day(let day): "day|\(day.timeIntervalSinceReferenceDate)"
            case .sport(let sport): "sport|\(sport.rawValue)"
            }
        }
    }

    /// A followed team's match shows twice: on top, and in its competition.
    private nonisolated struct Entry: Hashable, Sendable {
        let section: String
        let eventId: String
    }

    private static let highlightsId = "highlights"
    private static let daysBack = 3
    private static let daysAhead = 10
    private static let refreshInterval: Duration = .seconds(30)

    private let hub = SportsHub()
    private let follows = SportFollowStore.shared
    private let scores = ScoreGuard.shared
    private var pages: [String: Page] = [:]
    private var events: [String: SportEvent] = [:]
    private var headings: [String: String] = [:]
    private var cells: UICollectionViewDiffableDataSource<String, Entry>!
    private var cancellables = Set<AnyCancellable>()
    private var load: Task<Void, Never>?
    /// From asking for a day until every source answered: the hub itself starts a turn later.
    private var awaitsDay = false
    private var refresh: Task<Void, Never>?

    private var sport: Sport? {
        if case .sport(let sport) = selectedId.flatMap({ pages[$0] }) { sport } else { nil }
    }

    init() { super.init(gridLayout: Self.gridLayout(columns: 3, height: SportEventCell.height, hasHeaders: { _ in true })) }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        setUpGrid()
        setPages()

        Publishers.Merge3(hub.objectWillChange, follows.objectWillChange, scores.objectWillChange)
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.showEvents() }
            .store(in: &cancellables)
        LiveTVDataStore.shared.$isLoadingEPG
            .removeDuplicates().filter { !$0 }
            .sink { [hub] _ in Task { await hub.findBroadcasts() } }
            .store(in: &cancellables)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Left open past midnight, the days have moved.
        setPages()
        refresh?.cancel()
        refresh = Task { [hub] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.refreshInterval)
                if !Task.isCancelled { await hub.refreshLive() }
            }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        refresh?.cancel()
    }

    private func setUpGrid() {
        grid.register(SportEventCell.self, forCellWithReuseIdentifier: SportEventCell.reuseID)
        grid.register(HubHeaderView.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                      withReuseIdentifier: HubHeaderView.reuseID)
        cells = UICollectionViewDiffableDataSource(collectionView: grid) { [weak self] grid, indexPath, entry in
            let cell = grid.dequeueReusableCell(withReuseIdentifier: SportEventCell.reuseID, for: indexPath) as! SportEventCell
            if let self, let event = events[entry.eventId] { cell.configure(content(of: event)) }
            return cell
        }
        cells.supplementaryViewProvider = { [weak self] grid, kind, indexPath in
            let header = grid.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: HubHeaderView.reuseID,
                                                               for: indexPath) as! HubHeaderView
            let id = self?.cells.sectionIdentifier(for: indexPath.section)
            header.configure(title: id.flatMap { self?.headings[$0] } ?? "", style: .swiftUIInfiniteRow)
            return header
        }
    }

    // MARK: List

    private func setPages() {
        let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
        func days(_ offsets: some Sequence<Int>) -> [SideListItem] {
            offsets.compactMap { calendar.date(byAdding: .day, value: $0, to: today) }.map { day in
                item(.day(day), Self.title(of: day, today: today), "calendar")
            }
        }
        pages = [:]
        setSections([
            SideListSection(id: "days", items: days(0...Self.daysAhead)),
            SideListSection(id: "sports", title: String(localized: "Today by Sport"),
                            items: Sport.allCases.map { item(.sport($0), $0.title, $0.systemImage) }),
            SideListSection(id: "past", title: String(localized: "Results"),
                            items: days((1...Self.daysBack).map { -$0 })),
        ])
    }

    private func item(_ page: Page, _ title: String, _ symbol: String) -> SideListItem {
        pages[page.id] = page
        return SideListItem(id: page.id, title: title, mark: .symbol(symbol))
    }

    private static func title(of day: Date, today: Date) -> String {
        guard day != today else { return String(localized: "Today") }
        return day.formatted(.dateTime.weekday(.wide).day()).localizedCapitalized
    }

    override func showItem(_ id: String) {
        guard let page = pages[id] else { return }
        let day = if case .day(let day) = page { day } else { Calendar.current.startOfDay(for: Date()) }
        // Going from one sport of today to the next asks for nothing new.
        if day != hub.day || load == nil {
            load?.cancel()
            awaitsDay = true
            load = Task { [weak self, hub] in
                await hub.show(day)
                guard !Task.isCancelled else { return }
                self?.awaitsDay = false
                self?.showEvents()
            }
        }
        showEvents()
    }

    // MARK: Grid

    private func showEvents() {
        var sections = hub.sections(sport: sport, follows: follows).map { (id: $0.id, title: $0.competition.name, events: $0.events) }
        let highlights = hub.highlights(follows).filter { sport == nil || $0.competition?.sport == sport }
        if !highlights.isEmpty { sections.insert((Self.highlightsId, String(localized: "For You"), highlights), at: 0) }

        headings = Dictionary(uniqueKeysWithValues: sections.map { ($0.id, $0.title) })
        events = Dictionary(sections.flatMap(\.events).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var snapshot = NSDiffableDataSourceSnapshot<String, Entry>()
        for section in sections {
            var seen = Set<String>()
            snapshot.appendSections([section.id])
            snapshot.appendItems(section.events.map(\.id).filter { seen.insert($0).inserted }.map { Entry(section: section.id, eventId: $0) })
        }
        let shown = Set(cells.snapshot().itemIdentifiers)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter(shown.contains))
        cells.apply(snapshot, animatingDifferences: false)
        showState(isEmpty: sections.isEmpty)
    }

    private func showState(isEmpty: Bool) {
        guard isEmpty else { return setMessage(nil) }
        if awaitsDay || hub.isLoading { return setMessage(nil, isLoading: true) }
        let missing = Competition.all.filter { hub.failed.contains($0.id) && (sport == nil || $0.sport == sport) }
        setMessage(missing.isEmpty
            ? String(localized: "Nothing on this day.")
            : String(localized: "No answer for \(missing.map(\.name).formatted())."))
    }

    private func content(of event: SportEvent) -> SportEventCell.Content {
        let broadcasts = hub.broadcasts[event.id] ?? []
        let live = event.liveChannel(among: broadcasts, at: Date())
        let channel = live ?? (event.state == .scheduled ? broadcasts.first?.channel : nil)
        return .init(event: scores.shown(event), hidesScore: scores.hides(event),
                     channelName: channel.map { ChannelName.title(of: $0.name) }, isPlayable: live != nil)
    }

    private func event(at indexPath: IndexPath) -> SportEvent? {
        cells.itemIdentifier(for: indexPath).flatMap { events[$0.eventId] }
    }

    // MARK: Actions

    override func gridItemHeld(at indexPath: IndexPath, frame: CGRect?) {
        guard let event = event(at: indexPath) else { return }
        Task { await presentMenu(for: event, frame: frame) }
    }

    private func presentMenu(for event: SportEvent, frame: CGRect?) async {
        let broadcasts = hub.broadcasts[event.id] ?? []
        let replays = await EventReplays.find(for: event, broadcasts: broadcasts)
        guard presentedViewController == nil else { return }
        let menu = SportEventMenu.make(for: event, broadcasts: broadcasts, replays: replays, sourceFrame: frame, play: { [weak self] channel in
            if let self { LivePlayerPresenter.play(channel, from: self) }
        }, playReplay: { [weak self] replay in
            // Once seen, the result is no secret any more.
            if let self { ReplayPlayerViewController.present(replay, from: self) { ScoreGuard.shared.reveal(event.id) } }
        })
        present(menu, animated: false)
    }

    override func gridItemSelected(at indexPath: IndexPath) {
        guard let event = event(at: indexPath) else { return }
        if let channel = event.liveChannel(among: hub.broadcasts[event.id] ?? [], at: Date()) {
            LivePlayerPresenter.play(channel, from: self)
        } else {
            gridItemHeld(at: indexPath, frame: frameInWindow(of: indexPath))
        }
    }
}
