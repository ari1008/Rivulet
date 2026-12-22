// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// A poster in the grid of a `SideListPageViewController`, with a name, a line under it and a round mark in its corner.
final class PosterGridCell: UICollectionViewCell {
    static let reuseID = "PosterGridCell"
    static let height: CGFloat = 430
    private static let captionHeight: CGFloat = 76

    private let plate = UIView()
    private let posterView = UIImageView()
    /// Stands in for a poster that is missing or still loading.
    private let placeholderLabel = UILabel()
    private let badge = UIView()
    private let badgeSymbol = UIImageView()
    private let titleLabel = UILabel()
    private let captionLabel = UILabel()
    private var posterTask: Task<Void, Never>?
    private var poster: URL?

    override init(frame: CGRect) {
        super.init(frame: frame)
        plate.backgroundColor = UIColor(white: 0.17, alpha: 1)
        plate.layer.cornerRadius = 16
        plate.layer.cornerCurve = .continuous
        plate.clipsToBounds = true
        posterView.contentMode = .scaleAspectFill
        placeholderLabel.font = .systemFont(ofSize: 26, weight: .semibold)
        placeholderLabel.textColor = UIColor.white.withAlphaComponent(0.7)
        placeholderLabel.textAlignment = .center
        placeholderLabel.numberOfLines = 4
        badgeSymbol.tintColor = .white
        badgeSymbol.preferredSymbolConfiguration = .init(pointSize: 20, weight: .bold)
        badge.layer.cornerRadius = 21
        titleLabel.font = .systemFont(ofSize: 24, weight: .semibold)
        titleLabel.textColor = .white
        captionLabel.font = .systemFont(ofSize: 21)
        captionLabel.textColor = UIColor.white.withAlphaComponent(0.6)

        [plate, titleLabel, captionLabel].forEach(contentView.addSubview)
        [placeholderLabel, posterView, badge].forEach(plate.addSubview)
        badge.addSubview(badgeSymbol)
        [plate, titleLabel, captionLabel, placeholderLabel, posterView, badge, badgeSymbol].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            plate.topAnchor.constraint(equalTo: contentView.topAnchor),
            plate.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            plate.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            plate.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Self.captionHeight),

            posterView.topAnchor.constraint(equalTo: plate.topAnchor),
            posterView.bottomAnchor.constraint(equalTo: plate.bottomAnchor),
            posterView.leadingAnchor.constraint(equalTo: plate.leadingAnchor),
            posterView.trailingAnchor.constraint(equalTo: plate.trailingAnchor),
            placeholderLabel.centerYAnchor.constraint(equalTo: plate.centerYAnchor),
            placeholderLabel.leadingAnchor.constraint(equalTo: plate.leadingAnchor, constant: 14),
            placeholderLabel.trailingAnchor.constraint(equalTo: plate.trailingAnchor, constant: -14),
            badge.topAnchor.constraint(equalTo: plate.topAnchor, constant: 12),
            badge.trailingAnchor.constraint(equalTo: plate.trailingAnchor, constant: -12),
            badge.widthAnchor.constraint(equalToConstant: 42),
            badge.heightAnchor.constraint(equalToConstant: 42),
            badgeSymbol.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            badgeSymbol.centerYAnchor.constraint(equalTo: badge.centerYAnchor),

            titleLabel.topAnchor.constraint(equalTo: plate.bottomAnchor, constant: 14),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 4),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
            captionLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            captionLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            captionLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    struct Content {
        struct Mark {
            /// SF Symbol name.
            let symbol: String
            let color: UIColor
        }

        let title: String
        var caption: String?
        var poster: URL?
        var mark: Mark?
    }

    func configure(_ content: Content) {
        titleLabel.text = content.title
        captionLabel.text = content.caption
        badge.isHidden = content.mark == nil
        badge.backgroundColor = content.mark?.color
        badgeSymbol.image = content.mark.flatMap { UIImage(systemName: $0.symbol) }
        accessibilityLabel = [content.title, content.caption].compactMap(\.self).joined(separator: ", ")
        placeholderLabel.text = content.title
        guard content.poster != poster || posterView.image == nil else { return }
        poster = content.poster
        posterView.image = nil
        posterTask?.cancel()
        guard let poster else { return }
        posterTask = Task { [weak self] in
            guard let image = await ImageCacheManager.shared.image(for: poster, quality: .thumb), !Task.isCancelled else { return }
            self?.posterView.image = image
        }
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let focused = context.nextFocusedView === self
        layer.zPosition = focused ? 1 : 0
        coordinator.addCoordinatedAnimations {
            self.transform = focused ? CGAffineTransform(scaleX: 1.08, y: 1.08) : .identity
            self.plate.layer.borderWidth = focused ? 3 : 0
            self.plate.layer.borderColor = UIColor.white.withAlphaComponent(0.85).cgColor
            self.captionLabel.textColor = UIColor.white.withAlphaComponent(focused ? 0.85 : 0.6)
        }
    }
}
