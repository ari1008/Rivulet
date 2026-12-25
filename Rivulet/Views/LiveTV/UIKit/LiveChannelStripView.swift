// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// The channels around the one on screen, along the bottom of the player. Select changes channel without leaving the picture.
final class LiveChannelStripView: UIView {
    static let height: CGFloat = 124
    private static let cardWidth: CGFloat = 400

    var onSelect: ((UnifiedChannel) -> Void)?

    private(set) var stations: [Station] = []
    /// The card of the channel on screen.
    private var current: Int?
    private var holdsFocus = false
    private let store = LiveTVDataStore.shared
    private let layout = UICollectionViewFlowLayout()
    private let cards: UICollectionView

    override init(frame: CGRect) {
        cards = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)
        layout.scrollDirection = .horizontal
        layout.itemSize = CGSize(width: Self.cardWidth, height: Self.height)
        layout.minimumLineSpacing = 22
        cards.backgroundColor = .clear
        cards.clipsToBounds = false
        cards.contentInsetAdjustmentBehavior = .never
        cards.contentInset = UIEdgeInsets(top: 0, left: PlayerRailView.sideInset, bottom: 0, right: PlayerRailView.sideInset)
        cards.showsHorizontalScrollIndicator = false
        cards.dataSource = self
        cards.delegate = self
        cards.register(LiveChannelLineCell.self, forCellWithReuseIdentifier: LiveChannelLineCell.reuseID)
        addSubview(cards)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard cards.frame != bounds else { return }
        cards.frame = bounds
        centerCurrent()
    }

    /// `channel` is the one on screen.
    func show(_ stations: [Station], current channel: UnifiedChannel) {
        let isSame = stations == self.stations
        self.stations = stations
        current = stations.firstIndex { $0.copies.contains { $0.id == channel.id } }
        if isSame { return refresh() }
        cards.reloadData()
        centerCurrent()
    }

    /// Time went by, or the guide came in.
    func refresh() {
        for indexPath in cards.indexPathsForVisibleItems {
            if let cell = cards.cellForItem(at: indexPath) as? LiveChannelLineCell { configure(cell, at: indexPath) }
        }
    }

    private func configure(_ cell: LiveChannelLineCell, at indexPath: IndexPath) {
        guard stations.indices.contains(indexPath.item) else { return }
        let station = stations[indexPath.item], now = Date()
        cell.configure(station, program: store.program(on: station, at: now), now: now)
        cell.isOpen = indexPath.item == current && !holdsFocus
    }

    /// The channel on screen in the middle, for when the strip comes up.
    func centerCurrent() {
        guard let current, !bounds.isEmpty, !holdsFocus else { return }
        cards.layoutIfNeeded()
        cards.scrollToItem(at: IndexPath(item: current, section: 0), at: .centeredHorizontally, animated: false)
    }

    // MARK: Focus

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [cards] }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let holds = context.nextFocusedView?.isDescendant(of: self) == true
        guard holds != holdsFocus else { return }
        holdsFocus = holds
        coordinator.addCoordinatedAnimations { self.refresh() }
    }
}

extension LiveChannelStripView: UICollectionViewDataSource, UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { stations.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: LiveChannelLineCell.reuseID, for: indexPath) as! LiveChannelLineCell
        cell.style = .card
        store.channelAppeared(stations[indexPath.item].channel)
        configure(cell, at: indexPath)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        guard indexPath.item != current else { return }
        onSelect?(stations[indexPath.item].channel)
    }

    func indexPathForPreferredFocusedView(in collectionView: UICollectionView) -> IndexPath? {
        current.map { IndexPath(item: $0, section: 0) }
    }
}
