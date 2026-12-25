// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import UIKit

/// A station: its logo on a plate, its name, and what it shows now.
final class StationCell: UICollectionViewCell {
    static let reuseID = "StationCell"
    static let height: CGFloat = 250

    private let plate = UIView()
    private let logoView = UIImageView()
    /// Stands in for a logo that does not load.
    private let initialsLabel = UILabel()
    private let nameLabel = UILabel()
    private let programLabel = UILabel()
    private let progress = UIProgressView(progressViewStyle: .default)
    /// In the list being filled.
    private let check = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
    private var logoTask: Task<Void, Never>?
    private var logos: [URL]?

    override init(frame: CGRect) {
        super.init(frame: frame)
        plate.layer.cornerRadius = 18
        plate.layer.cornerCurve = .continuous
        logoView.contentMode = .scaleAspectFit
        initialsLabel.font = .systemFont(ofSize: 30, weight: .bold)
        initialsLabel.textColor = UIColor.white.withAlphaComponent(0.85)
        initialsLabel.textAlignment = .center
        initialsLabel.numberOfLines = 2
        nameLabel.font = .systemFont(ofSize: 26, weight: .semibold)
        nameLabel.textColor = .white
        programLabel.font = .systemFont(ofSize: 21)
        programLabel.textColor = UIColor.white.withAlphaComponent(0.6)
        progress.trackTintColor = UIColor.white.withAlphaComponent(0.2)
        progress.progressTintColor = AppColors.progress

        check.preferredSymbolConfiguration = .init(pointSize: 30, weight: .bold)
            .applying(UIImage.SymbolConfiguration(paletteColors: [.black, .white]))

        [plate, logoView, initialsLabel, nameLabel, programLabel, progress, check].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            ($0 === plate || $0 === nameLabel || $0 === programLabel ? contentView : plate).addSubview($0)
        }
        NSLayoutConstraint.activate([
            plate.topAnchor.constraint(equalTo: contentView.topAnchor),
            plate.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            plate.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            plate.heightAnchor.constraint(equalToConstant: 168),

            logoView.centerXAnchor.constraint(equalTo: plate.centerXAnchor),
            logoView.centerYAnchor.constraint(equalTo: plate.centerYAnchor),
            logoView.widthAnchor.constraint(equalTo: plate.widthAnchor, multiplier: 0.6),
            logoView.heightAnchor.constraint(equalTo: plate.heightAnchor, multiplier: 0.58),
            initialsLabel.centerYAnchor.constraint(equalTo: plate.centerYAnchor),
            initialsLabel.leadingAnchor.constraint(equalTo: plate.leadingAnchor, constant: 16),
            initialsLabel.trailingAnchor.constraint(equalTo: plate.trailingAnchor, constant: -16),
            progress.leadingAnchor.constraint(equalTo: plate.leadingAnchor, constant: 20),
            progress.trailingAnchor.constraint(equalTo: plate.trailingAnchor, constant: -20),
            progress.bottomAnchor.constraint(equalTo: plate.bottomAnchor, constant: -12),
            progress.heightAnchor.constraint(equalToConstant: 4),
            check.topAnchor.constraint(equalTo: plate.topAnchor, constant: 12),
            check.trailingAnchor.constraint(equalTo: plate.trailingAnchor, constant: -12),

            nameLabel.topAnchor.constraint(equalTo: plate.bottomAnchor, constant: 14),
            nameLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 4),
            nameLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
            programLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 2),
            programLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            programLabel.trailingAnchor.constraint(equalTo: nameLabel.trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        applyFocus(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        logoTask?.cancel()
        logos = nil
    }

    /// A tile that does something, at the end of the stations.
    func configure(title: String, symbol: String) {
        logoTask?.cancel()
        logos = nil
        nameLabel.text = title
        accessibilityLabel = title
        accessibilityTraits = .button
        programLabel.text = nil
        initialsLabel.isHidden = true
        progress.isHidden = true
        check.isHidden = true
        logoView.image = UIImage(systemName: symbol)
        logoView.tintColor = .white
    }

    func configure(_ station: Station, program: UnifiedProgram?, isChecked: Bool = false, now: Date = Date()) {
        nameLabel.text = station.name
        check.isHidden = !isChecked
        accessibilityTraits = isChecked ? [.button, .selected] : .button
        programLabel.text = program?.displayTitle
        accessibilityLabel = [station.name, program?.displayTitle].compactMap(\.self).joined(separator: ", ")
        progress.isHidden = program == nil
        if let program {
            let length = program.endTime.timeIntervalSince(program.startTime)
            progress.progress = length > 0 ? Float(now.timeIntervalSince(program.startTime) / length) : 0
        }
        guard station.logos != logos else { return }
        logos = station.logos
        initialsLabel.text = station.name
        initialsLabel.isHidden = false
        logoView.image = nil
        logoTask?.cancel()
        logoTask = Task { [weak self] in await self?.loadLogo(among: station.logos.prefix(3)) }
    }

    /// The first logo that loads, among the few the station's copies come with.
    private func loadLogo(among urls: ArraySlice<URL>) async {
        for url in urls {
            let image = await ImageCacheManager.shared.image(for: url, quality: .thumb)?.legibleChannelLogo
            if Task.isCancelled { return }
            guard let image else { continue }
            logoView.image = image
            initialsLabel.isHidden = true
            return
        }
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let focused = context.nextFocusedView === self
        layer.zPosition = focused ? 1 : 0
        coordinator.addCoordinatedAnimations { self.applyFocus(focused) }
    }

    private func applyFocus(_ focused: Bool) {
        plate.backgroundColor = UIColor(white: focused ? 0.3 : 0.15, alpha: 1)
        transform = focused ? CGAffineTransform(scaleX: 1.07, y: 1.07) : .identity
        programLabel.textColor = UIColor.white.withAlphaComponent(focused ? 0.85 : 0.6)
    }
}
