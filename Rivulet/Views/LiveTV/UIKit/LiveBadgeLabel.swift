// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// "LIVE" on red.
final class LiveBadgeLabel: UILabel {
    override init(frame: CGRect) {
        super.init(frame: frame)
        text = String(localized: "LIVE")
        font = .systemFont(ofSize: 21, weight: .bold)
        textColor = .white
        textAlignment = .center
        backgroundColor = AppColors.live
        layer.cornerRadius = 8
        clipsToBounds = true
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + 24, height: size.height + 10)
    }
}
