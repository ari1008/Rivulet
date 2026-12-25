// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import UIKit

/// Live TV: chips on top, the channels of the open page on the left, and what the focused one shows on the right.
/// Select plays a channel, and a held Select opens its menu.
final class LiveChannelPageViewController: UIViewController {
    private enum Metrics {
        static let side = MediaRowMetrics.rowLeading
        static let listWidth: CGFloat = 680
        static let paneLeading: CGFloat = 860
        static let chipsTop = ShellPillMetrics.contentClearance + 4
        static let listTop = chipsTop + LiveChipBarView.height + 20
        static let artHeight: CGFloat = 720
    }

    /// Only this source's channels; nil for all of them.
    private let sourceId: String?
    private let makeGuide: () -> UIViewController
    private let model = LiveTVPageModel()
    private let home = LiveHomeModel()
    private let store = LiveTVDataStore.shared
    private let lists = ChannelListStore.shared

    private let backdrop = LiveBackdropView()
    private let chips = LiveChipBarView()
    private let list = LiveChannelListView()
    private let pane = LiveProgrammePaneView()
    private let messageLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)

    private var cancellables = Set<AnyCancellable>()
    private var minuteTimer: Timer?
    private var building: Task<Void, Never>?
    /// What keeps the featured programme up to date while the page shows.
    private var following: [Task<Void, Never>] = []
    private var shownScope: LiveTVScope?
    /// The line focus rested on last; nil until there is one.
    private var chosen: Station?
    private var hasPickedPage = false

    /// `makeGuide` builds the guide by time, which is SwiftUI.
    init(sourceId: String?, makeGuide: @escaping () -> UIViewController) {
        self.sourceId = sourceId
        self.makeGuide = makeGuide
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppColors.background
        setUpViews()
        chips.onSelect = { [weak self] in self?.open($0) }
        list.onFocus = { [weak self] in self?.focused($0) }
        list.onSelect = { [weak self] in self?.play($0.channel) }
        list.onHold = { [weak self] station, frame in
            guard let self else { return }
            presentMenu(store.program(on: station, at: Date()), on: station.channel, frame: frame)
        }
        pane.onOpen = { [weak self] in self?.presentMenu($0, on: $1, frame: $2) }

        model.readCountries()
        // Published values change just before they are stored, so this reads them a turn later.
        Publishers.MergeMany(
            model.$page.map { _ in }.eraseToAnyPublisher(), model.$lineup.map { _ in }.eraseToAnyPublisher(),
            home.$home.map { $0?.featured }.removeDuplicates().map { _ in }.eraseToAnyPublisher(),
            lists.objectWillChange.eraseToAnyPublisher(), store.$isLoadingChannels.removeDuplicates().map { _ in }.eraseToAnyPublisher()
        )
        .debounce(for: .milliseconds(50), scheduler: DispatchQueue.main)
        .sink { [weak self] in self?.rebuild() }
        .store(in: &cancellables)
        store.$epg
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshPrograms() }
            .store(in: &cancellables)
        store.$isLoadingEPG.removeDuplicates().filter { !$0 }
            .sink { [home] _ in Task { await home.findMatchChannels() } }
            .store(in: &cancellables)

        showChips()
        Task { [store] in
            if store.channels.isEmpty { await store.loadChannels() }
            if store.epg.isEmpty { await store.loadEPG(startDate: Date(), hours: LiveTVDataStore.refreshWindowHours) }
            await store.refreshScheduledRecordings()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshPrograms()
        following = [Task { [home, model] in await home.follow(model) }, Task { [home] in await home.followMatches() }]
        minuteTimer = .scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPrograms() }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Again on each appear: handlers are asked newest first.
        MenuPressInterceptor.register(self)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        MenuPressInterceptor.resign(self)
        minuteTimer?.invalidate()
        following.forEach { $0.cancel() }
    }

    private func setUpViews() {
        messageLabel.font = .systemFont(ofSize: 30, weight: .medium)
        messageLabel.textColor = AppColors.secondaryText
        messageLabel.numberOfLines = 0
        spinner.color = .white
        pane.isHidden = true
        [backdrop, list, chips, pane, messageLabel, spinner].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backdrop.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.68),
            backdrop.heightAnchor.constraint(equalToConstant: Metrics.artHeight),
            chips.topAnchor.constraint(equalTo: view.topAnchor, constant: Metrics.chipsTop),
            chips.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Metrics.side),
            chips.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Metrics.side),
            list.topAnchor.constraint(equalTo: view.topAnchor, constant: Metrics.listTop),
            list.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            list.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Metrics.side),
            list.widthAnchor.constraint(equalToConstant: Metrics.listWidth),
            pane.topAnchor.constraint(equalTo: list.topAnchor),
            pane.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Metrics.paneLeading),
            pane.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Metrics.side),
            pane.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -48),
            messageLabel.topAnchor.constraint(equalTo: list.topAnchor, constant: 24),
            messageLabel.leadingAnchor.constraint(equalTo: list.leadingAnchor),
            messageLabel.widthAnchor.constraint(equalTo: list.widthAnchor),
            spinner.centerXAnchor.constraint(equalTo: list.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        list.clipsToBounds = true
    }

    // MARK: Content

    /// Shown on the viewer's own channels only.
    private var featured: FeaturedProgramme? { model.scope == .mine ? home.home?.featured : nil }

    private func rebuild() {
        if case .list(let id) = model.scope, lists.list(id) == nil { return model.scope = .mine }
        showChips()
        guard let page = model.current else { return showState() }
        building?.cancel()
        building = Task { [weak self, featured, sourceId] in
            let built = await LiveChannelList.build(page.sections, featured: featured?.channel, sourceId: sourceId)
            guard let self, !Task.isCancelled else { return }
            if built.isEmpty, startElsewhere() { return }
            show(built, of: page.scope)
        }
    }

    private func show(_ built: LiveChannelList, of scope: LiveTVScope) {
        let isNewPage = scope != shownScope, hadLines = !list.list.isEmpty
        shownScope = scope
        if isNewPage || built != list.list {
            if isNewPage { chosen = nil }
            list.show(built, isNewPage: isNewPage)
        }
        refreshPrograms()
        showState()
        if !hadLines, !built.isEmpty {
            NotificationCenter.default.post(name: .contentBecameFocusable, object: nil)
            // Focus waited on the chips.
            if !hasPickedPage { setNeedsFocusUpdate() }
        }
    }

    /// With no channel of their own yet, the viewer starts on their country. True when that page is on its way.
    private func startElsewhere() -> Bool {
        guard !hasPickedPage, model.scope == .mine, !store.channels.isEmpty else { return false }
        if model.lineup != nil, !model.isCatchingUp {
            model.scope = LiveChip.firstPage(countries: model.lineup?.countries ?? [])
        }
        return true
    }

    private func showChips() {
        let all = LiveChip.all(countries: model.lineup?.countries ?? [], lists: lists.lists, current: model.scope,
                               hasRecordings: store.hasRecordingSources)
        chips.show(all, titles: all.map { $0.title(lineup: model.lineup) }, selected: .page(model.scope))
    }

    private func showState() {
        let isReady = model.current != nil && shownScope == model.scope
        let isLoading = !isReady || (list.list.isEmpty && (store.isLoadingChannels || model.isCatchingUp))
        if isLoading, store.channelsError == nil { spinner.startAnimating() } else { spinner.stopAnimating() }
        list.isHidden = !isReady
        messageLabel.text = emptyMessage
        messageLabel.isHidden = isLoading && store.channelsError == nil || !list.list.isEmpty
    }

    private var emptyMessage: String {
        if store.channels.isEmpty { return store.channelsError ?? String(localized: "Your Live TV sources returned no channels.") }
        return switch model.scope {
        case .mine: String(localized: "No favorites yet. Hold Select on a channel to add it here.")
        case .list: String(localized: "This list has no channel yet.")
        default: String(localized: "None of these channels is in your sources right now.")
        }
    }

    private func refreshPrograms() {
        list.refresh()
        showPane()
    }

    /// The line focus rests on, else the first, which is the featured one when there is one.
    private func showPane() {
        let shown = chosen ?? list.list.sections.first?.stations.first
        pane.isHidden = shown == nil
        guard let shown else { return backdrop.show(nil) }
        let now = Date()
        pane.show(shown, match: featured?.channel.id == shown.channel.id ? featured?.match : nil, at: now)
        backdrop.show(store.program(on: shown, at: now))
    }

    private func focused(_ station: Station) {
        guard station != chosen else { return }
        chosen = station
        showPane()
    }

    // MARK: Actions

    private func open(_ chip: LiveChip) {
        switch chip {
        case .page(let scope):
            hasPickedPage = true
            model.scope = scope
            showChips()
        case .sport: cover(with: SportViewController())
        case .channels: cover(with: LiveChannelsViewController())
        case .whatsOn: cover(with: LiveBrowseViewController(sourceIdFilter: sourceId))
        case .guide: cover(with: makeGuide())
        case .recordings: cover(with: LiveRecordingsViewController())
        }
    }

    private func cover(with page: UIViewController) {
        page.modalPresentationStyle = .fullScreen
        present(page, animated: true)
    }

    private func play(_ channel: UnifiedChannel) {
        // One source's page leaves the others' channels out: the folder of the channel then stands in for it.
        LivePlayerPresenter.play(channel, on: sourceId == nil ? model.current?.channels ?? [] : [], from: self)
    }

    private func presentMenu(_ program: UnifiedProgram?, on channel: UnifiedChannel, frame: CGRect?) {
        LiveProgramMenu.present(
            program: program, channel: channel, from: self, sourceFrame: frame,
            onWatch: { [weak self] in self?.play($0) },
            onMultiview: { [weak self] channel in
                if let self { LivePlayerPresenter.openMultiview(adding: channel, from: self) }
            })
    }

    // MARK: Focus

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        list.isHidden || list.list.isEmpty ? [chips] : [list]
    }

    private func moveFocusToTop() {
        list.aimAtTop()
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
    }
}

extension LiveChannelPageViewController: MenuBackHandling, SidebarTabReselecting {
    /// From further down to the first line; from there it declines, so the sidebar opens.
    func handleMenuBack() -> Bool {
        guard isViewLoaded, let focused = UIFocusSystem.focusSystem(for: view)?.focusedItem as? UIView,
              focused.isDescendant(of: view), focused.isDescendant(of: pane) || !list.isAtTop else { return false }
        moveFocusToTop()
        return true
    }

    func reselectSidebarTab() { moveFocusToTop() }
}
