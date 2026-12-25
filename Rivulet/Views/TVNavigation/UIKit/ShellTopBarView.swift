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
    private var buttons: [ShellTopBarButton] { row.arrangedSubviews.compactMap { $0 as? ShellTopBarButton } }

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
            for item in items {
                let button = ShellTopBarButton(item: item)
                button.onPress = { [weak self] in self?.onSelect?(item) }
                row.addArrangedSubview(button)
            }
        }
        self.selected = selected
        updateButtons()
    }

    private func updateButtons() {
        for button in buttons { button.update(isSelected: button.item.kind == selected, barHoldsFocus: holdsFocus) }
    }

    // MARK: Focus

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        [buttons.first { $0.item.kind == selected } ?? buttons.first].compactMap(\.self)
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        holdsFocus = context.nextFocusedView?.isDescendant(of: self) == true
        coordinator.addCoordinatedAnimations { self.updateButtons() }
    }
}

private final class ShellTopBarButton: UIControl {
    let item: ShellTopBarItem
    var onPress: (() -> Void)?

    private let label = UILabel()
    private let icon = UIImageView(image: UIImage(systemName: "magnifyingglass"))
    private var takesFocus = false

    init(item: ShellTopBarItem) {
        self.item = item
        super.init(frame: .zero)
        layer.cornerRadius = (ShellTopBarView.Metrics.height - 2 * ShellTopBarView.Metrics.inset) / 2
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOffset = CGSize(width: 0, height: 10)
        layer.shadowRadius = 14
        isAccessibilityElement = true
        accessibilityLabel = item.title

        label.text = item.title
        label.font = .systemFont(ofSize: 29, weight: .semibold)
        icon.preferredSymbolConfiguration = .init(pointSize: 28, weight: .semibold)
        // Search is its symbol alone.
        let content: UIView = item.kind == .search ? icon : label
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        let margin: CGFloat = item.kind == .search ? 24 : 32
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: margin),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -margin),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var canBecomeFocused: Bool { takesFocus }

    func update(isSelected: Bool, barHoldsFocus: Bool) {
        takesFocus = isSelected || barHoldsFocus
        accessibilityTraits = isSelected ? [.button, .selected] : .button
        // White is where focus is, or the open page while focus is elsewhere.
        let isWhite = barHoldsFocus ? isFocused : isSelected
        backgroundColor = isWhite ? AppColors.prominent : isSelected ? AppColors.raisedSurface : .clear
        label.textColor = isWhite ? AppColors.onProminent : AppColors.text
        icon.tintColor = label.textColor
        transform = isFocused && !UIAccessibility.isReduceMotionEnabled ? CGAffineTransform(scaleX: 1.06, y: 1.06) : .identity
        layer.shadowOpacity = isFocused ? 0.4 : 0
    }

    // Select does not fire .primaryActionTriggered on a plain UIControl on tvOS.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.contains(where: { $0.type == .select }) { onPress?() } else { super.pressesBegan(presses, with: event) }
    }

    override func accessibilityActivate() -> Bool {
        onPress?()
        return true
    }
}
