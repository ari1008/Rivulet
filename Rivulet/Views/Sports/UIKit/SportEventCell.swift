// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import UIKit

/// A match in its two clubs' colors: when, on which channel, both teams and the score.
final class SportEventCell: UICollectionViewCell {
    static let reuseID = "SportEventCell"
    static let height: CGFloat = 216

    struct Content {
        /// As it may be shown: without its result while that is hidden.
        let event: SportEvent
        let hidesScore: Bool
        /// The best channel showing it, on now or later.
        let channelName: String?
        /// Select plays that channel now.
        let isPlayable: Bool
    }

    private let card = SportGradientView()
    private let statusLabel = UILabel()
    private let statusPill = UIView()
    private let channelIcon = UIImageView()
    private let channelLabel = UILabel()
    private let home = SportSideView()
    private let away = SportSideView()
    private let titleLabel = UILabel()
    private let stageLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        card.layer.cornerRadius = 18
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowRadius = 24
        layer.shadowOffset = CGSize(width: 0, height: 16)
        layer.shadowOpacity = 0

        statusLabel.font = .monospacedDigitSystemFont(ofSize: 21, weight: .bold)
        statusLabel.textColor = .white
        statusPill.layer.cornerRadius = 8
        statusPill.layer.cornerCurve = .continuous
        channelIcon.tintColor = .white
        channelIcon.preferredSymbolConfiguration = .init(pointSize: 20, weight: .semibold)
        channelLabel.font = .systemFont(ofSize: 21, weight: .medium)
        channelLabel.textColor = .white
        channelLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.font = .systemFont(ofSize: 28, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 2
        stageLabel.font = .systemFont(ofSize: 22)
        stageLabel.textColor = UIColor.white.withAlphaComponent(0.75)

        let channel = UIStackView(arrangedSubviews: [channelIcon, channelLabel])
        channel.spacing = 8
        channel.alignment = .center
        let body = UIStackView(arrangedSubviews: [home, away, titleLabel, stageLabel])
        body.axis = .vertical
        body.spacing = 12

        contentView.addSubview(card)
        [statusPill, statusLabel, channel, body].forEach { card.addSubview($0) }
        [card, statusPill, statusLabel, channel, body].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            statusLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: 20),
            statusLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 28),
            statusPill.topAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -5),
            statusPill.bottomAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 5),
            statusPill.leadingAnchor.constraint(equalTo: statusLabel.leadingAnchor, constant: -10),
            statusPill.trailingAnchor.constraint(equalTo: statusLabel.trailingAnchor, constant: 10),

            channel.centerYAnchor.constraint(equalTo: statusLabel.centerYAnchor),
            channel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
            channel.leadingAnchor.constraint(greaterThanOrEqualTo: statusPill.trailingAnchor, constant: 12),

            body.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            body.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
            body.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -22),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ content: Content) {
        let event = content.event
        card.colors = event.gradient
        statusLabel.text = event.statusText
        statusPill.backgroundColor = event.state == .live ? .systemRed : .clear

        channelLabel.text = content.channelName
        channelIcon.image = content.channelName == nil ? nil : UIImage(systemName: content.isPlayable ? "play.fill" : "tv")

        let isMatch = event.home != nil && event.away != nil
        home.isHidden = !isMatch
        away.isHidden = !isMatch
        titleLabel.isHidden = isMatch
        stageLabel.isHidden = isMatch || event.stage == nil
        if let homeSide = event.home, let awaySide = event.away {
            let hasWinner = homeSide.isWinner || awaySide.isWinner
            home.configure(homeSide, hidesScore: content.hidesScore, isFaded: hasWinner && !homeSide.isWinner)
            away.configure(awaySide, hidesScore: content.hidesScore, isFaded: hasWinner && !awaySide.isWinner)
        } else {
            titleLabel.text = event.title ?? event.name
            stageLabel.text = event.stage
        }
        let score = [event.home?.score, event.away?.score].compactMap(\.self).joined(separator: " – ")
        accessibilityLabel = [event.name, score, event.statusText, content.channelName ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let focused = context.nextFocusedView === self
        layer.zPosition = focused ? 1 : 0
        coordinator.addCoordinatedAnimations {
            self.transform = focused ? CGAffineTransform(scaleX: 1.07, y: 1.07) : .identity
            self.layer.shadowOpacity = focused ? 0.55 : 0
            self.card.layer.borderWidth = focused ? 3 : 0
            self.card.layer.borderColor = UIColor.white.withAlphaComponent(0.85).cgColor
        }
    }
}

/// Colors blended from the top left corner to the bottom right one.
final class SportGradientView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }

    var colors: [UIColor] = [] {
        didSet { (layer as? CAGradientLayer)?.colors = colors.map(\.cgColor) }
    }

    init() {
        super.init(frame: .zero)
        let gradient = layer as? CAGradientLayer
        gradient?.startPoint = CGPoint(x: 0, y: 0)
        gradient?.endPoint = CGPoint(x: 1, y: 1)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// One team of a match: crest, name, score.
private final class SportSideView: UIStackView {
    private let crest = UIImageView()
    private let nameLabel = UILabel()
    private let scoreLabel = UILabel()
    private var crestTask: Task<Void, Never>?
    private var logo: URL?

    init() {
        super.init(frame: .zero)
        spacing = 14
        alignment = .center
        crest.contentMode = .scaleAspectFit
        crest.tintColor = UIColor.white.withAlphaComponent(0.5)
        nameLabel.font = .systemFont(ofSize: 28, weight: .semibold)
        nameLabel.textColor = .white
        scoreLabel.font = .monospacedDigitSystemFont(ofSize: 32, weight: .bold)
        scoreLabel.textColor = .white
        scoreLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        scoreLabel.setContentHuggingPriority(.required, for: .horizontal)
        [crest, nameLabel, scoreLabel].forEach(addArrangedSubview)
        NSLayoutConstraint.activate([
            crest.widthAnchor.constraint(equalToConstant: 48),
            crest.heightAnchor.constraint(equalToConstant: 48),
        ])
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ side: SportEvent.Side, hidesScore: Bool, isFaded: Bool) {
        nameLabel.text = side.team.shortName
        scoreLabel.text = hidesScore ? "–" : side.score
        alpha = isFaded ? 0.6 : 1
        guard side.team.logo != logo || crest.image == nil else { return }
        logo = side.team.logo
        crestTask?.cancel()
        crest.image = UIImage(systemName: side.team.competition?.sport.systemImage ?? "sportscourt")
        guard let logo else { return }
        crestTask = Task { [weak self] in
            guard let image = await ImageCacheManager.shared.image(for: logo, quality: .thumb), !Task.isCancelled else { return }
            self?.crest.image = image
        }
    }
}

extension SportTeam {
    var tint: UIColor? { tintComponents.map { UIColor(red: $0.red, green: $0.green, blue: $0.blue, alpha: 1) } }
}

extension SportEvent {
    /// Colors from one side to the other, dark in between.
    var gradient: [UIColor] {
        let plain = UIColor(white: 0.22, alpha: 1)
        return [home?.team.tint ?? plain, UIColor(white: 0.1, alpha: 1), away?.team.tint ?? plain]
    }

    var statusText: String {
        switch state {
        case .live: clock ?? String(localized: "LIVE")
        case .finished: String(localized: "Finished")
        case .postponed: String(localized: "Postponed")
        case .scheduled: hasTime ? start.formatted(date: .omitted, time: .shortened) : ""
        }
    }
}
