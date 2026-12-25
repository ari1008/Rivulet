// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// One choice of a bar where a single one is open: white when it is, or when focus is on it.
/// Focus enters the bar on the open choice, as in the system's tab bar.
final class ChoiceCapsule: UIControl {
    var onPress: (() -> Void)?
    private(set) var isChosen = false

    private let label = UILabel()
    private let icon = UIImageView()
    private let restingColor: UIColor
    private var takesFocus = false

    /// With a `symbol`, the title is only spoken.
    init(title: String, symbol: String? = nil, fontSize: CGFloat, height: CGFloat, restingColor: UIColor = .clear) {
        self.restingColor = restingColor
        super.init(frame: .zero)
        layer.cornerRadius = height / 2
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOffset = CGSize(width: 0, height: 10)
        layer.shadowRadius = 14
        isAccessibilityElement = true
        accessibilityLabel = title

        label.text = title
        label.font = .systemFont(ofSize: fontSize, weight: .semibold)
        icon.image = symbol.flatMap { UIImage(systemName: $0) }
        icon.preferredSymbolConfiguration = .init(pointSize: fontSize, weight: .semibold)
        let content: UIView = symbol == nil ? label : icon
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        let margin = height * (symbol == nil ? 0.46 : 0.34)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: height),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: margin),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -margin),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var canBecomeFocused: Bool { takesFocus }

    func update(isSelected: Bool, barHoldsFocus: Bool) {
        isChosen = isSelected
        takesFocus = isSelected || barHoldsFocus
        accessibilityTraits = isSelected ? [.button, .selected] : .button
        let isWhite = barHoldsFocus ? isFocused : isSelected
        backgroundColor = isWhite ? AppColors.prominent : isSelected ? AppColors.raisedSurface : restingColor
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
