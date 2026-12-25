// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// The channels of the Live TV page, one line each under the headings of their sections.
final class LiveChannelListView: UIView {
    private enum Metrics {
        static let gap: CGFloat = 8
        static let headerHeight: CGFloat = 52
    }

    var onFocus: ((Station) -> Void)?
    var onSelect: ((Station) -> Void)?
    var onHold: ((Station, _ frame: CGRect?) -> Void)?

    private(set) var list = LiveChannelList()
    /// The line focus was on last, to come back to.
    private var last: (station: Station, scope: LiveTVScope)?
    private let store = LiveTVDataStore.shared
    private let layout = UICollectionViewFlowLayout()
    private let grid: UICollectionView

    override init(frame: CGRect) {
        grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)
        layout.minimumLineSpacing = Metrics.gap
        grid.backgroundColor = .clear
        grid.contentInsetAdjustmentBehavior = .never
        grid.contentInset.bottom = 60
        grid.showsVerticalScrollIndicator = false
        grid.remembersLastFocusedIndexPath = true
        grid.dataSource = self
        grid.delegate = self
        grid.register(LiveChannelLineCell.self, forCellWithReuseIdentifier: LiveChannelLineCell.reuseID)
        grid.register(HubHeaderView.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                      withReuseIdentifier: HubHeaderView.reuseID)
        grid.addGestureRecognizer(TileLongPress.makeRecognizer(target: self, action: #selector(held)))
        addSubview(grid)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        grid.frame = bounds
        layout.itemSize = CGSize(width: bounds.width, height: LiveChannelLineCell.height)
    }

    // MARK: Content

    /// `isNewPage` starts again from the top; else the line that had focus keeps it.
    func show(_ list: LiveChannelList, isNewPage: Bool) {
        self.list = list
        if isNewPage { last = nil }
        grid.remembersLastFocusedIndexPath = false
        grid.reloadData()
        grid.remembersLastFocusedIndexPath = true
        if isNewPage { scrollToTop() }
    }

    /// Time went by, or the guide came in.
    func refresh() {
        for indexPath in grid.indexPathsForVisibleItems {
            if let cell = grid.cellForItem(at: indexPath) as? LiveChannelLineCell { configure(cell, at: indexPath) }
        }
    }

    private func configure(_ cell: LiveChannelLineCell, at indexPath: IndexPath) {
        guard let station = list[indexPath] else { return }
        let now = Date()
        cell.configure(station, program: store.program(on: station, at: now), now: now)
    }

    // MARK: Focus

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [grid] }

    var isAtTop: Bool { TileLongPress.focusedCell(in: grid).map { $0 == IndexPath(item: 0, section: 0) } ?? true }

    /// The caller then asks for a focus update.
    func aimAtTop() {
        last = nil
        grid.remembersLastFocusedIndexPath = false
        scrollToTop()
        grid.remembersLastFocusedIndexPath = true
    }

    private func scrollToTop() {
        grid.setContentOffset(.zero, animated: false)
        grid.layoutIfNeeded()
    }

    @objc private func held(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, let indexPath = TileLongPress.focusedCell(in: grid), let station = list[indexPath] else { return }
        onHold?(station, grid.cellForItem(at: indexPath).map { $0.convert($0.bounds, to: nil) })
    }
}

extension LiveChannelListView: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    func numberOfSections(in collectionView: UICollectionView) -> Int { list.sections.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        list.sections[section].stations.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: LiveChannelLineCell.reuseID, for: indexPath) as! LiveChannelLineCell
        if let station = list[indexPath] { store.channelAppeared(station.channel) }
        configure(cell, at: indexPath)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: HubHeaderView.reuseID,
                                                                     for: indexPath) as! HubHeaderView
        header.configure(title: list.sections[indexPath.section].title ?? "", style: .swiftUIInfiniteRow)
        return header
    }

    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, referenceSizeForHeaderInSection section: Int) -> CGSize {
        list.sections[section].title == nil ? .zero : CGSize(width: bounds.width, height: Metrics.headerHeight)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        list[indexPath].map { onSelect?($0) }
    }

    func indexPathForPreferredFocusedView(in collectionView: UICollectionView) -> IndexPath? {
        last.flatMap { list.indexPath(of: $0.station, in: $0.scope) } ?? (list.isEmpty ? nil : IndexPath(item: 0, section: 0))
    }

    func collectionView(_ collectionView: UICollectionView, didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
                        with coordinator: UIFocusAnimationCoordinator) {
        guard let indexPath = context.nextFocusedIndexPath, let station = list[indexPath] else { return }
        last = (station, list.sections[indexPath.section].scope)
        onFocus?(station)
    }
}
