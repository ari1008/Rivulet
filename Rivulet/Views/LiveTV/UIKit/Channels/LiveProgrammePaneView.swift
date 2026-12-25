// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// Beside the list: what a channel shows now, and what follows on it. It never plays the channel by itself.
final class LiveProgrammePaneView: UIView {
    var onOpen: ((UnifiedProgram, UnifiedChannel, _ frame: CGRect) -> Void)?

    private let badge = LiveBadgeLabel()
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let progress = UIProgressView(progressViewStyle: .default)
    private let nextLabel = UILabel()
    private let cards = (0..<3).map { _ in LiveNextProgrammeCard() }
    private let store = LiveTVDataStore.shared
    /// Leads Right to the cards from any line of the list.
    private let bridge = UIFocusGuide()

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.font = .systemFont(ofSize: 68, weight: .heavy)
        titleLabel.textColor = AppColors.text
        titleLabel.numberOfLines = 2
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.7
        detailLabel.font = .systemFont(ofSize: 28, weight: .medium)
        detailLabel.textColor = AppColors.secondaryText
        progress.progressTintColor = AppColors.progress
        progress.trackTintColor = AppColors.progressTrack
        nextLabel.font = .systemFont(ofSize: 30, weight: .bold)
        nextLabel.textColor = AppColors.text
        nextLabel.text = String(localized: "Up Next")

        let row = UIStackView(arrangedSubviews: cards)
        row.distribution = .fillEqually
        row.spacing = 24
        [badge, titleLabel, detailLabel, progress, nextLabel, row].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        addLayoutGuide(bridge)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            nextLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            nextLabel.bottomAnchor.constraint(equalTo: row.topAnchor, constant: -18),
            progress.leadingAnchor.constraint(equalTo: leadingAnchor),
            progress.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.78),
            progress.heightAnchor.constraint(equalToConstant: 8),
            progress.bottomAnchor.constraint(equalTo: nextLabel.topAnchor, constant: -56),
            detailLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            detailLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            detailLabel.bottomAnchor.constraint(equalTo: progress.topAnchor, constant: -24),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            titleLabel.bottomAnchor.constraint(equalTo: detailLabel.topAnchor, constant: -8),
            badge.leadingAnchor.constraint(equalTo: leadingAnchor),
            badge.bottomAnchor.constraint(equalTo: titleLabel.topAnchor, constant: -10),

            bridge.topAnchor.constraint(equalTo: topAnchor),
            bridge.leadingAnchor.constraint(equalTo: leadingAnchor),
            bridge.widthAnchor.constraint(equalToConstant: 2),
            bridge.bottomAnchor.constraint(equalTo: row.topAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// `match` is the one the channel was put forward for.
    func show(_ station: Station, match: SportEvent?, at now: Date) {
        let channel = station.channel
        let program = store.program(on: station, at: now)
        titleLabel.text = match?.name ?? program?.displayTitle ?? channel.plainName
        detailLabel.text = program.map { program in
            [program.category, channel.plainName, program.timeRange].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
        } ?? String(localized: "No Guide")
        progress.isHidden = program == nil
        progress.progress = Float(program?.progress(at: now) ?? 0)

        let next = store.programs(on: station, after: now, limit: cards.count)
        nextLabel.isHidden = next.isEmpty
        for (index, card) in cards.enumerated() {
            card.alpha = index < next.count ? 1 : 0
            card.isUserInteractionEnabled = index < next.count
            guard index < next.count else { continue }
            card.show(next[index], on: channel)
            card.onOpen = { [weak self] in self?.onOpen?($0, channel, $1) }
        }
        bridge.preferredFocusEnvironments = [cards[0]]
        bridge.isEnabled = !next.isEmpty
    }
}
