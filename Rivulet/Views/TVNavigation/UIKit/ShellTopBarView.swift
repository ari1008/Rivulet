// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// The bar on top of the main pages: Home, Live TV, Sport, Library and Search.
/// Focus always enters it on the open page's place, as in the system's tab bar.
final class ShellTopBarView: UIView {

    enum Metrics {
        static let top: CGFloat = 48
        static let height: CGFloat = 76
        static let inset: CGFloat = 4
        static let gap: CGFloat = 4
    }

    var onSelect: ((ShellTopBarItem) -> Void)?

    private let row = UIStackView()
    private var items: [ShellTopBarItem] = []
    private var selected: ShellTopBarItem.Kind?
    private var holdsFocus = false
    private var buttons: [ChoiceCapsule] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AppColors.surface
        layer.cornerRadius = Metrics.height / 2
        row.spacing = Metrics.gap
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Metrics.height),
            row.topAnchor.constraint(equalTo: topAnchor, constant: Metrics.inset),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Metrics.inset),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Metrics.inset),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.inset),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ items: [ShellTopBarItem], selected: ShellTopBarItem.Kind?) {
        if items != self.items {
            self.items = items
            buttons.forEach { $0.removeFromSuperview() }
            buttons = items.map { item in
                // Search is its symbol alone.
                let button = ChoiceCapsule(title: item.title, symbol: item.kind == .search ? "magnifyingglass" : nil, fontSize: 29,
                                           height: Metrics.height - 2 * Metrics.inset)
                button.onPress = { [weak self] in self?.onSelect?(item) }
                return button
            }
            buttons.forEach(row.addArrangedSubview)
        }
        self.selected = selected
        updateButtons()
    }

    private func updateButtons() {
        for (button, item) in zip(buttons, items) { button.update(isSelected: item.kind == selected, barHoldsFocus: holdsFocus) }
    }

    // MARK: Focus

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        [buttons.first(where: \.isChosen) ?? buttons.first].compactMap(\.self)
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        holdsFocus = context.nextFocusedView?.isDescendant(of: self) == true
        coordinator.addCoordinatedAnimations { self.updateButtons() }
    }
}
