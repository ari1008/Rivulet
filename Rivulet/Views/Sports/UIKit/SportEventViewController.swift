// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import UIKit

/// The page of one match or race: the score and what can be done on the left, what happened on the right.
final class SportEventViewController: UIViewController {
    private enum Metrics {
        static let margin: CGFloat = 80
        static let leftWidth: CGFloat = 760
        static let gap: CGFloat = 60
        static let scoreHeight: CGFloat = 400
    }

    private let page: SportEventPage
    private let scores = ScoreGuard.shared
    private let scoreboard = SportScoreboardView()
    private let actionStack = UIStackView()
    private let actionScroll = UIScrollView()
    private let table = UITableView(frame: .zero, style: .grouped)
    private let message = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)
    private var sections: [SportEventSection] = []
    private var subscriptions: Set<AnyCancellable> = []
    private var following: Task<Void, Never>?

    init(event: SportEvent) {
        page = SportEventPage(event: event)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(white: 0.06, alpha: 1)
        setUpLeft()
        setUpTable()
        Publishers.Merge3(page.objectWillChange, scores.objectWillChange, SportFollowStore.shared.objectWillChange)
            .debounce(for: .milliseconds(100), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.show() }
            .store(in: &subscriptions)
        LiveTVDataStore.shared.$isLoadingEPG
            .removeDuplicates().filter { !$0 }
            .sink { [page] _ in Task { await page.findChannels() } }
            .store(in: &subscriptions)
        show()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        following?.cancel()
        following = Task { [page] in await page.follow() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        following?.cancel()
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [actionStack] }

    // MARK: Views

    private func setUpLeft() {
        actionStack.axis = .vertical
        actionScroll.showsVerticalScrollIndicator = false
        // A focused row is a little taller than its place.
        actionScroll.contentInset = .init(top: 8, left: 0, bottom: 8, right: 0)
        actionScroll.addSubview(actionStack)
        [scoreboard, actionScroll].forEach(view.addSubview)
        [scoreboard, actionScroll, actionStack].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        let content = actionScroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            scoreboard.topAnchor.constraint(equalTo: view.topAnchor, constant: Metrics.margin),
            scoreboard.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Metrics.margin),
            scoreboard.widthAnchor.constraint(equalToConstant: Metrics.leftWidth),
            scoreboard.heightAnchor.constraint(equalToConstant: Metrics.scoreHeight),
            actionScroll.topAnchor.constraint(equalTo: scoreboard.bottomAnchor, constant: 24),
            actionScroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            actionScroll.leadingAnchor.constraint(equalTo: scoreboard.leadingAnchor),
            actionScroll.trailingAnchor.constraint(equalTo: scoreboard.trailingAnchor),
            actionStack.topAnchor.constraint(equalTo: content.topAnchor),
            actionStack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            actionStack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            actionStack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            actionStack.widthAnchor.constraint(equalTo: actionScroll.frameLayoutGuide.widthAnchor),
        ])
    }

    private func setUpTable() {
        table.dataSource = self
        table.delegate = self
        table.backgroundColor = .clear
        table.rowHeight = SportEventLineCell.height
        table.contentInsetAdjustmentBehavior = .never
        table.contentInset = .init(top: Metrics.margin - 30, left: 0, bottom: Metrics.margin, right: 0)
        table.register(SportEventLineCell.self, forCellReuseIdentifier: SportEventLineCell.reuseID)
        message.font = .systemFont(ofSize: 30, weight: .medium)
        message.textColor = UIColor.white.withAlphaComponent(0.6)
        message.textAlignment = .center
        message.numberOfLines = 0
        for part in [table, message, spinner] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
        }
        NSLayoutConstraint.activate([
            table.topAnchor.constraint(equalTo: view.topAnchor),
            table.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            table.leadingAnchor.constraint(equalTo: scoreboard.trailingAnchor, constant: Metrics.gap),
            table.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Metrics.margin),
            message.centerXAnchor.constraint(equalTo: table.centerXAnchor),
            message.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            message.widthAnchor.constraint(lessThanOrEqualTo: table.widthAnchor, constant: -80),
            spinner.centerXAnchor.constraint(equalTo: table.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    // MARK: Content

    private func show() {
        let hidesScore = scores.hides(page.event), event = scores.shown(page.event)
        scoreboard.configure(event, hidesScore: hidesScore)
        showActions(SportEventMenu.actions(for: page.event, broadcasts: page.broadcasts ?? [], replays: page.replays,
                                           handlers: .init(playing: page.event, from: self)).flatMap(\.self))
        sections = SportEventSection.sections(for: event, recap: page.recap, broadcasts: page.broadcasts ?? [], hidesScore: hidesScore)
        table.reloadData()
        showMessage(hidesScore: hidesScore)
    }

    /// Rows that stay are changed in place, so focus stays on them.
    private func showActions(_ actions: [TileMenuAction]) {
        let rows = actionStack.arrangedSubviews.compactMap { $0 as? MenuRowButton }
        for (row, action) in zip(rows, actions) { row.apply(action) }
        for row in rows.dropFirst(actions.count) { row.removeFromSuperview() }
        for action in actions.dropFirst(rows.count) {
            actionStack.addArrangedSubview(MenuRowButton(action: action) { handler in handler() })
        }
    }

    private func showMessage(hidesScore: Bool) {
        let isWaiting = sections.isEmpty && !hidesScore && (page.isLoadingRecap || page.broadcasts == nil)
        if isWaiting { spinner.startAnimating() } else { spinner.stopAnimating() }
        message.isHidden = isWaiting || !sections.isEmpty
        message.text = if hidesScore {
            String(localized: "The score is hidden, and what happened with it.")
        } else if page.event.state == .scheduled {
            String(localized: "No channel in your guide names this event yet.")
        } else {
            String(localized: "Nothing more is known about this event.")
        }
    }
}

// MARK: - Table

extension SportEventViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { sections[section].lines.count }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: SportEventLineCell.reuseID, for: indexPath)
        (cell as? SportEventLineCell)?.configure(sections[indexPath.section].lines[indexPath.row])
        return cell
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat { 70 }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let label = UILabel()
        label.font = .systemFont(ofSize: 29, weight: .bold)
        label.textColor = UIColor.white.withAlphaComponent(0.6)
        label.text = sections[section].title
        label.accessibilityTraits = .header
        let header = UIView()
        label.frame = CGRect(x: 24, y: 24, width: 800, height: 40)
        header.addSubview(label)
        return header
    }
}
