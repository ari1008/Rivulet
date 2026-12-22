// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import UIKit

/// Both sides of a match and the score between them, over the clubs' colors; for a race, its name.
final class SportScoreboardView: UIView {
    private let background = SportGradientView()
    private let captionLabel = UILabel()
    private let scoreLabel = UILabel()
    private let statusLabel = UILabel()
    private let titleLabel = UILabel()
    private let home = SportCrestView()
    private let away = SportCrestView()

    init() {
        super.init(frame: .zero)
        layer.cornerRadius = 32
        layer.cornerCurve = .continuous
        clipsToBounds = true
        background.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(background)

        captionLabel.font = .systemFont(ofSize: 25, weight: .medium)
        captionLabel.textColor = UIColor.white.withAlphaComponent(0.85)
        scoreLabel.font = .monospacedDigitSystemFont(ofSize: 76, weight: .bold)
        statusLabel.font = .monospacedDigitSystemFont(ofSize: 27, weight: .semibold)
        titleLabel.font = .systemFont(ofSize: 46, weight: .bold)
        titleLabel.numberOfLines = 3
        for label in [scoreLabel, statusLabel, titleLabel] { label.textColor = .white }
        for label in [captionLabel, scoreLabel, statusLabel, titleLabel] {
            label.textAlignment = .center
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.5
        }

        let middle = UIStackView(arrangedSubviews: [scoreLabel, titleLabel, statusLabel])
        middle.axis = .vertical
        middle.spacing = 10
        for part in [captionLabel, home, middle, away] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
        }
        let sideWidth: CGFloat = 220
        NSLayoutConstraint.activate([
            captionLabel.topAnchor.constraint(equalTo: topAnchor, constant: 30),
            captionLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 30),
            captionLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -30),
            home.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            home.widthAnchor.constraint(equalToConstant: sideWidth),
            home.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 20),
            away.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            away.widthAnchor.constraint(equalToConstant: sideWidth),
            away.centerYAnchor.constraint(equalTo: home.centerYAnchor),
            middle.centerXAnchor.constraint(equalTo: centerXAnchor),
            middle.centerYAnchor.constraint(equalTo: home.centerYAnchor),
        ])
        middleBetweenSides = middle.widthAnchor.constraint(equalToConstant: 250)
        middleAlone = middle.widthAnchor.constraint(equalToConstant: 680)
        isAccessibilityElement = true
        accessibilityTraits = .staticText
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var middleBetweenSides: NSLayoutConstraint!
    private var middleAlone: NSLayoutConstraint!

    /// `event` comes without its result while that is hidden.
    func configure(_ event: SportEvent, hidesScore: Bool) {
        background.colors = event.gradient
        let isMatch = event.home != nil && event.away != nil
        middleBetweenSides.isActive = false
        middleAlone.isActive = false
        (isMatch ? middleBetweenSides : middleAlone)?.isActive = true

        captionLabel.text = [event.competition?.name, isMatch ? event.title : nil, isMatch ? event.stage : nil]
            .compactMap(\.self).joined(separator: " · ")
        titleLabel.text = event.name
        titleLabel.isHidden = isMatch
        let points = [event.home?.score, event.away?.score].compactMap(\.self)
        scoreLabel.text = hidesScore ? "– : –" : points.joined(separator: " – ")
        scoreLabel.isHidden = !isMatch || (points.isEmpty && !hidesScore)
        statusLabel.text = Self.status(of: event)
        for (view, side) in [(home, event.home), (away, event.away)] {
            view.isHidden = !isMatch
            if let side { view.configure(side.team) }
        }
        accessibilityLabel = [event.name, scoreLabel.isHidden ? "" : scoreLabel.text ?? "", captionLabel.text ?? "", statusLabel.text ?? ""]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private static func status(of event: SportEvent) -> String {
        let day = event.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return switch event.state {
        case .live: event.statusText
        case .scheduled, .finished, .postponed: [day, event.statusText].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }
}

/// A team's crest over its name.
private final class SportCrestView: UIStackView {
    private let crest = UIImageView()
    private let nameLabel = UILabel()
    private var logo: URL?
    private var load: Task<Void, Never>?

    init() {
        super.init(frame: .zero)
        axis = .vertical
        alignment = .center
        spacing = 18
        crest.contentMode = .scaleAspectFit
        crest.tintColor = UIColor.white.withAlphaComponent(0.5)
        nameLabel.font = .systemFont(ofSize: 29, weight: .semibold)
        nameLabel.textColor = .white
        nameLabel.textAlignment = .center
        nameLabel.numberOfLines = 2
        [crest, nameLabel].forEach(addArrangedSubview)
        crest.widthAnchor.constraint(equalToConstant: 130).isActive = true
        crest.heightAnchor.constraint(equalToConstant: 130).isActive = true
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ team: SportTeam) {
        nameLabel.text = team.name
        guard crest.image == nil || team.logo != logo else { return }
        logo = team.logo
        load?.cancel()
        crest.image = UIImage(systemName: team.competition?.sport.systemImage ?? "sportscourt")
        guard let logo else { return }
        load = Task { [weak self] in
            guard let image = await ImageCacheManager.shared.image(for: logo, quality: .thumb), !Task.isCancelled else { return }
            self?.crest.image = image
        }
    }
}
