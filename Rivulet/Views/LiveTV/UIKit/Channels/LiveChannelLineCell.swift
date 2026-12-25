// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// A station's line in the Live TV list: its logo in a ring, its name, what it shows and until when.
final class LiveChannelLineCell: UICollectionViewCell {
    static let reuseID = "LiveChannelLineCell"
    static let height: CGFloat = 104

    private let ring = ChannelRingView(size: 76)
    private let nameLabel = UILabel()
    private let programLabel = UILabel()
    private let endLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerRadius = 20
        contentView.layer.cornerCurve = .continuous
        nameLabel.font = .systemFont(ofSize: 22, weight: .medium)
        programLabel.font = .systemFont(ofSize: 28, weight: .bold)
        endLabel.font = .monospacedDigitSystemFont(ofSize: 24, weight: .medium)
        endLabel.setContentHuggingPriority(.required, for: .horizontal)
        endLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let texts = UIStackView(arrangedSubviews: [nameLabel, programLabel])
        texts.axis = .vertical
        texts.spacing = 2
        let line = UIStackView(arrangedSubviews: [ring, texts, endLabel])
        line.alignment = .center
        line.spacing = 20
        line.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(line)
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            line.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24),
            line.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        applyFocus(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ station: Station, program: UnifiedProgram?, now: Date) {
        ring.show(station, progress: program?.progress(at: now))
        nameLabel.text = station.listName
        programLabel.text = program?.displayTitle ?? String(localized: "No Guide")
        endLabel.text = program?.endTime.formatted(date: .omitted, time: .shortened)
        accessibilityLabel = [station.listName, programLabel.text, program?.untilText].compactMap(\.self).joined(separator: ", ")
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let focused = context.nextFocusedView === self
        coordinator.addCoordinatedAnimations { self.applyFocus(focused) }
    }

    private func applyFocus(_ focused: Bool) {
        contentView.backgroundColor = focused ? AppColors.prominent : .clear
        programLabel.textColor = focused ? AppColors.onProminent : AppColors.text
        let secondary = focused ? AppColors.onProminent.withAlphaComponent(0.65) : AppColors.secondaryText
        nameLabel.textColor = secondary
        endLabel.textColor = secondary
    }
}
