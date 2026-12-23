// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import UIKit

/// One row of a `SideListPageViewController`.
struct SideListItem: Hashable {
    enum Mark: Hashable {
        case symbol(String)
        case emoji(String)
    }

    let id: String
    let title: String
    var mark: Mark?
    var detail: String?
}

struct SideListSection: Hashable {
    /// Unique on the page; two sources may share a title.
    let id: String
    var title: String?
    let items: [SideListItem]
}

/// A page with a list on the left and a grid on the right, as the Settings of tvOS.
/// Resting on a row shows what it holds; Right goes there, and Left or Menu comes back.
/// Subclasses give the list its rows and fill `grid` in `showItem`.
class SideListPageViewController: UIViewController {

    enum Metrics {
        static let top = ShellPillMetrics.contentClearance
        static let listWidth: CGFloat = 420
        static let gridLeading: CGFloat = MediaRowMetrics.rowLeading + listWidth + 40
        /// Room for a focused cell to grow without being cut.
        static let growth: CGFloat = 24
        static let gap: CGFloat = 32
        /// What the grid's cells share, between its two margins.
        static let gridWidth: CGFloat = 1920 - gridLeading - MediaRowMetrics.rowTrailing
    }

    let grid: UICollectionView
    private let list = UITableView(frame: .zero, style: .grouped)
    private let bridge = UIFocusGuide()
    private let messageLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)

    private var rows: UITableViewDiffableDataSource<String, String>!
    private var items: [String: SideListItem] = [:]
    private var titles: [String: String] = [:]
    private(set) var selectedId: String?
    /// The row focus rests on, until the page follows it.
    private var pendingSelection: DispatchWorkItem?
    /// Where the grid goes back to; a grid filled anew starts at its first cell.
    private var lastGridFocus: IndexPath?
    /// Read once by `preferredFocusEnvironments`.
    private var aimsAtGrid = false

    init(gridLayout: UICollectionViewLayout) {
        grid = UICollectionView(frame: .zero, collectionViewLayout: gridLayout)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: For subclasses

    /// Fills the grid with what the row `id` holds. Called once for each change of row.
    func showItem(_ id: String) {}

    /// Select on the row `id`. True when the page answered it itself instead of going to the grid.
    func rowSelected(_ id: String) -> Bool { false }

    /// The row to open on, before the viewer has picked one.
    var initialItemId: String? { rows.snapshot().itemIdentifiers.first }

    final func setSections(_ sections: [SideListSection]) {
        let sections = sections.filter { !$0.items.isEmpty }
        let previous = items
        items = Dictionary(sections.flatMap(\.items).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        titles = Dictionary(sections.compactMap { section in section.title.map { (section.id, $0) } }, uniquingKeysWith: { first, _ in first })
        var snapshot = NSDiffableDataSourceSnapshot<String, String>()
        for section in sections {
            snapshot.appendSections([section.id])
            snapshot.appendItems(section.items.map(\.id), toSection: section.id)
        }
        snapshot.reconfigureItems(items.keys.filter { previous[$0] != nil && previous[$0] != items[$0] })
        rows.apply(snapshot, animatingDifferences: false)
        if selectedId.flatMap({ items[$0] }) == nil, let first = initialItemId { select(first) }
        if !snapshot.itemIdentifiers.isEmpty {
            NotificationCenter.default.post(name: .contentBecameFocusable, object: nil)
        }
    }

    /// Goes to the row `id`, focus included.
    final func openRow(_ id: String) {
        guard items[id] != nil else { return }
        select(id)
        moveFocus(toGrid: false)
    }

    /// Stands in for an empty grid; nil shows the grid alone.
    final func setMessage(_ text: String?, isLoading: Bool = false) {
        messageLabel.text = text
        messageLabel.isHidden = text == nil
        if isLoading { spinner.startAnimating() } else { spinner.stopAnimating() }
    }

    /// A grid of `columns` cells in each line, with a header over each section that has one.
    static func gridLayout(columns: Int, height: CGFloat, hasHeaders: @escaping (Int) -> Bool = { _ in false }) -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { section, _ in
            let width = ((Metrics.gridWidth - CGFloat(columns - 1) * Metrics.gap) / CGFloat(columns)).rounded(.down)
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute(width), heightDimension: .absolute(height)))
            let line = NSCollectionLayoutGroup.horizontal(
                layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height)), subitems: [item])
            line.interItemSpacing = .fixed(Metrics.gap)
            let layout = NSCollectionLayoutSection(group: line)
            // The margins are `Metrics`' own: the screen's safe area would add its own to them.
            layout.contentInsetsReference = .none
            layout.interGroupSpacing = Metrics.gap
            layout.contentInsets = .init(top: Metrics.growth, leading: Metrics.growth, bottom: Metrics.gap, trailing: Metrics.growth)
            if hasHeaders(section) {
                layout.boundarySupplementaryItems = [.init(
                    layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(56)),
                    elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)]
            }
            return layout
        }
    }

    /// Opens a title's page over this one.
    final func showDetail(_ item: MediaItem) {
        var top: UIViewController = self
        while let presented = top.presentedViewController { top = presented }
        top.present(PreviewCarouselViewController(items: [item], selectedIndex: 0, sourceFrame: .zero, sourceTarget: nil,
                                                  standaloneDetail: true, onDismiss: { _ in }), animated: true)
    }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(white: 0.06, alpha: 1)
        setUpList()

        grid.backgroundColor = .clear
        grid.delegate = self
        grid.contentInsetAdjustmentBehavior = .never
        grid.contentInset.bottom = 60
        grid.addGestureRecognizer(TileLongPress.makeRecognizer(target: self, action: #selector(gridHeld)))
        let play = UITapGestureRecognizer(target: self, action: #selector(playPausePressed))
        play.allowedPressTypes = [NSNumber(value: UIPress.PressType.playPause.rawValue)]
        grid.addGestureRecognizer(play)

        messageLabel.font = .systemFont(ofSize: 30, weight: .medium)
        messageLabel.textColor = UIColor.white.withAlphaComponent(0.6)
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 0
        messageLabel.isHidden = true
        spinner.color = .white

        [list, grid, messageLabel, spinner].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }
        view.addLayoutGuide(bridge)
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: view.topAnchor, constant: Metrics.top),
            list.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            list.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: MediaRowMetrics.rowLeading),
            list.widthAnchor.constraint(equalToConstant: Metrics.listWidth),

            grid.topAnchor.constraint(equalTo: list.topAnchor),
            grid.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            grid.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Metrics.gridLeading - Metrics.growth),
            grid.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: Metrics.growth - MediaRowMetrics.rowTrailing),

            // Between the two, so a cell level with no row, or a row level with no cell, still has a way across.
            bridge.topAnchor.constraint(equalTo: list.topAnchor),
            bridge.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            bridge.leadingAnchor.constraint(equalTo: list.trailingAnchor),
            bridge.trailingAnchor.constraint(equalTo: grid.leadingAnchor),

            messageLabel.centerXAnchor.constraint(equalTo: grid.centerXAnchor),
            messageLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            messageLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 900),
            spinner.centerXAnchor.constraint(equalTo: grid.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Again on each appear: handlers are asked newest first.
        MenuPressInterceptor.register(self)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        MenuPressInterceptor.resign(self)
    }

    private func setUpList() {
        list.backgroundColor = .clear
        list.delegate = self
        list.contentInsetAdjustmentBehavior = .never
        list.sectionHeaderTopPadding = 0
        list.rowHeight = SideListCell.height
        list.register(SideListCell.self, forCellReuseIdentifier: SideListCell.reuseID)
        rows = UITableViewDiffableDataSource(tableView: list) { [weak self] table, indexPath, id in
            let cell = table.dequeueReusableCell(withIdentifier: SideListCell.reuseID, for: indexPath) as! SideListCell
            if let item = self?.items[id] { cell.configure(item, isOpen: id == self?.selectedId) }
            return cell
        }
    }

    // MARK: Selection

    private func select(_ id: String) {
        pendingSelection?.cancel()
        pendingSelection = nil
        guard id != selectedId else { return }
        selectedId = id
        for case let cell as SideListCell in list.visibleCells {
            cell.isOpen = list.indexPath(for: cell).flatMap(rows.itemIdentifier) == id
        }
        grid.setContentOffset(.zero, animated: false)
        lastGridFocus = nil
        showItem(id)
    }

    /// Follows focus once it settles: a sweep down the list does not fill the grid at every row.
    private func follow(_ id: String) {
        pendingSelection?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.select(id) }
        pendingSelection = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    // MARK: Focus

    override var preferredFocusEnvironments: [UIFocusEnvironment] { aimsAtGrid ? [grid, list] : [list, grid] }

    private func holdsFocus(_ container: UIView) -> Bool {
        (UIFocusSystem.focusSystem(for: view)?.focusedItem as? UIView)?.isDescendant(of: container) == true
    }

    /// Goes to a grid filled just now.
    final func focusGrid() {
        grid.layoutIfNeeded()
        DispatchQueue.main.async { [weak self] in self?.moveFocus(toGrid: true) }
    }

    private func moveFocus(toGrid: Bool) {
        aimsAtGrid = toGrid
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
        aimsAtGrid = false
    }

    override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
        // Leaving for the grid before it followed the row: fill it first, then go.
        if pendingSelection != nil, context.previouslyFocusedView?.isDescendant(of: list) == true,
           context.nextFocusedView?.isDescendant(of: grid) == true {
            openFocusedRow()
            return false
        }
        return super.shouldUpdateFocus(in: context)
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let isInList = context.nextFocusedView?.isDescendant(of: list) == true
        bridge.preferredFocusEnvironments = isInList ? [grid] : [list]
        if let indexPath = TileLongPress.focusedCell(in: grid) { lastGridFocus = indexPath }
    }

    /// Shows the focused row's content and goes there.
    private func openFocusedRow() {
        let cell = UIFocusSystem.focusSystem(for: view)?.focusedItem as? UITableViewCell
        guard let id = cell.flatMap(list.indexPath).flatMap(rows.itemIdentifier) else { return }
        select(id)
        focusGrid()
    }

    // MARK: Play/Pause and hold

    @objc private func playPausePressed() {
        TileLongPress.focusedCell(in: grid).map(gridItemPlayed)
    }

    /// Select on the cell at `indexPath`.
    func gridItemSelected(at indexPath: IndexPath) {}

    /// Play/Pause on the cell at `indexPath`. What Select does, unless the page can start it at once.
    func gridItemPlayed(at indexPath: IndexPath) { gridItemSelected(at: indexPath) }

    /// A held Select on the cell at `indexPath`.
    func gridItemHeld(at indexPath: IndexPath, frame: CGRect?) {}

    @objc private func gridHeld(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, let indexPath = TileLongPress.focusedCell(in: grid) else { return }
        gridItemHeld(at: indexPath, frame: frameInWindow(of: indexPath))
    }

    final func frameInWindow(of indexPath: IndexPath) -> CGRect? {
        grid.cellForItem(at: indexPath).map { $0.convert($0.bounds, to: nil) }
    }
}

extension SideListPageViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        gridItemSelected(at: indexPath)
    }

    func indexPathForPreferredFocusedView(in collectionView: UICollectionView) -> IndexPath? {
        guard let last = lastGridFocus, last.section < collectionView.numberOfSections,
              last.item < collectionView.numberOfItems(inSection: last.section) else { return nil }
        return last
    }
}

extension SideListPageViewController: UITableViewDelegate {
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let title = rows.sectionIdentifier(for: section).flatMap({ titles[$0] }) else { return nil }
        return SideListHeader(title: title)
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        rows.sectionIdentifier(for: section).flatMap { titles[$0] } == nil ? .leastNormalMagnitude : 64
    }

    func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? { nil }
    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat { .leastNormalMagnitude }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if let id = rows.itemIdentifier(for: indexPath), rowSelected(id) { return select(id) }
        openFocusedRow()
    }

    /// Coming back to the list lands on the open row.
    func indexPathForPreferredFocusedView(in tableView: UITableView) -> IndexPath? {
        selectedId.flatMap(rows.indexPath)
    }

    func tableView(_ tableView: UITableView, didUpdateFocusIn context: UITableViewFocusUpdateContext,
                   with coordinator: UIFocusAnimationCoordinator) {
        guard let id = context.nextFocusedIndexPath.flatMap(rows.itemIdentifier) else { return }
        follow(id)
    }
}

extension SideListPageViewController: MenuBackHandling, SidebarTabReselecting {
    /// From the grid to the list; from the list it declines, so the sidebar opens.
    func handleMenuBack() -> Bool {
        guard isViewLoaded, holdsFocus(grid) else { return false }
        moveFocus(toGrid: false)
        return true
    }

    func reselectSidebarTab() {
        guard let first = rows.snapshot().itemIdentifiers.first else { return }
        select(first)
        list.setContentOffset(.zero, animated: false)
        moveFocus(toGrid: false)
    }
}

// MARK: - Rows

private final class SideListCell: UITableViewCell {
    static let reuseID = "SideListCell"
    static let height: CGFloat = 70

    private let plate = UIView()
    private let emojiLabel = UILabel()
    private let symbolView = UIImageView()
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()

    /// Its content is in the grid.
    var isOpen = false {
        didSet {
            applyColors(focused: isFocused)
            accessibilityTraits = isOpen ? [.button, .selected] : .button
        }
    }

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundConfiguration = .clear()
        focusStyle = .custom
        selectionStyle = .none
        plate.layer.cornerRadius = 16
        plate.layer.cornerCurve = .continuous
        emojiLabel.font = .systemFont(ofSize: 30)
        symbolView.contentMode = .scaleAspectFit
        symbolView.preferredSymbolConfiguration = .init(pointSize: 26, weight: .medium)
        titleLabel.font = .systemFont(ofSize: 29, weight: .medium)
        detailLabel.font = .monospacedDigitSystemFont(ofSize: 23, weight: .regular)
        detailLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        detailLabel.setContentHuggingPriority(.required, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [emojiLabel, symbolView, titleLabel, detailLabel])
        stack.spacing = 16
        stack.alignment = .center
        plate.addSubview(stack)
        contentView.addSubview(plate)
        [plate, stack].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            plate.topAnchor.constraint(equalTo: contentView.topAnchor),
            plate.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            plate.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            plate.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stack.leadingAnchor.constraint(equalTo: plate.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: plate.trailingAnchor, constant: -20),
            stack.centerYAnchor.constraint(equalTo: plate.centerYAnchor),
            emojiLabel.widthAnchor.constraint(equalToConstant: 40),
            symbolView.widthAnchor.constraint(equalToConstant: 40),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ item: SideListItem, isOpen: Bool) {
        titleLabel.text = item.title
        detailLabel.text = item.detail
        detailLabel.isHidden = item.detail == nil
        emojiLabel.text = if case .emoji(let emoji) = item.mark { emoji } else { nil }
        emojiLabel.isHidden = emojiLabel.text == nil
        symbolView.image = if case .symbol(let name) = item.mark { UIImage(systemName: name) } else { nil }
        symbolView.isHidden = symbolView.image == nil
        self.isOpen = isOpen
        accessibilityLabel = [item.title, item.detail].compactMap(\.self).joined(separator: ", ")
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let focused = context.nextFocusedView === self
        coordinator.addCoordinatedAnimations { self.applyColors(focused: focused) }
    }

    /// The sidebar's colors: solid white under focus, a faint plate on the open row.
    private func applyColors(focused: Bool) {
        plate.backgroundColor = UIColor.white.withAlphaComponent(focused ? 0.91 : isOpen ? 0.16 : 0)
        let text = focused ? UIColor.black : UIColor.white.withAlphaComponent(isOpen ? 1 : 0.7)
        titleLabel.textColor = text
        symbolView.tintColor = text
        detailLabel.textColor = text.withAlphaComponent(0.55)
    }
}

private final class SideListHeader: UIView {
    init(title: String) {
        super.init(frame: .zero)
        let label = UILabel()
        label.text = title
        label.font = .systemFont(ofSize: 24, weight: .semibold)
        label.textColor = UIColor.white.withAlphaComponent(0.55)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
