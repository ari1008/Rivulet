// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// The chips above the channels.
final class LiveChipBarView: UIView {
    static let height: CGFloat = 60

    var onSelect: ((LiveChip) -> Void)?

    private let scroller = UIScrollView()
    private let row = UIStackView()
    private var buttons: [ChoiceCapsule] = []
    private var chips: [LiveChip] = []
    private var titles: [String] = []
    private var selected: LiveChip?
    private var holdsFocus = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        // Focused chips grow past the bar.
        scroller.clipsToBounds = false
        scroller.contentInsetAdjustmentBehavior = .never
        scroller.showsHorizontalScrollIndicator = false
        row.spacing = 16
        [scroller, row].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(scroller)
        scroller.addSubview(row)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            scroller.topAnchor.constraint(equalTo: topAnchor),
            scroller.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroller.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroller.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: scroller.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: scroller.contentLayoutGuide.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: scroller.contentLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: scroller.contentLayoutGuide.trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// `titles` go with `chips`: a list may have been renamed.
    func show(_ chips: [LiveChip], titles: [String], selected: LiveChip) {
        self.selected = selected
        if chips != self.chips || titles != self.titles {
            self.chips = chips
            self.titles = titles
            buttons.forEach { $0.removeFromSuperview() }
            buttons = zip(chips, titles).map { chip, title in
                let button = ChoiceCapsule(title: title, fontSize: 26, height: Self.height, restingColor: AppColors.surface)
                button.onPress = { [weak self] in self?.onSelect?(chip) }
                return button
            }
            buttons.forEach(row.addArrangedSubview)
        }
        updateButtons()
    }

    private func updateButtons() {
        for (button, chip) in zip(buttons, chips) { button.update(isSelected: chip == selected, barHoldsFocus: holdsFocus) }
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        [buttons.first(where: \.isChosen) ?? buttons.first].compactMap(\.self)
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        holdsFocus = context.nextFocusedView?.isDescendant(of: self) == true
        coordinator.addCoordinatedAnimations { self.updateButtons() }
    }
}
