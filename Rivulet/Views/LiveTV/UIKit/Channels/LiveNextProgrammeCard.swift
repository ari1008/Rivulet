// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// A programme to come on the channel shown: its picture, when it starts, its title. Select opens its menu.
final class LiveNextProgrammeCard: UIView {
    var onOpen: ((UnifiedProgram, _ frame: CGRect) -> Void)?

    private let picture = UIImageView()
    private let nameLabel = UILabel()
    private let timeLabel = UILabel()
    private let titleLabel = UILabel()
    private var program: UnifiedProgram?
    private var pictureTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        picture.contentMode = .scaleAspectFill
        picture.backgroundColor = AppColors.surface
        picture.layer.cornerRadius = 16
        picture.layer.cornerCurve = .continuous
        picture.layer.borderColor = AppColors.prominent.cgColor
        picture.clipsToBounds = true
        nameLabel.font = .systemFont(ofSize: 24, weight: .semibold)
        nameLabel.textColor = AppColors.secondaryText
        nameLabel.textAlignment = .center
        nameLabel.numberOfLines = 2
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 22, weight: .medium)
        timeLabel.textColor = AppColors.secondaryText
        titleLabel.font = .systemFont(ofSize: 25, weight: .semibold)
        titleLabel.textColor = AppColors.text
        [picture, nameLabel, timeLabel, titleLabel].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        NSLayoutConstraint.activate([
            picture.topAnchor.constraint(equalTo: topAnchor),
            picture.leadingAnchor.constraint(equalTo: leadingAnchor),
            picture.trailingAnchor.constraint(equalTo: trailingAnchor),
            picture.heightAnchor.constraint(equalTo: picture.widthAnchor, multiplier: 9 / 16),
            nameLabel.centerYAnchor.constraint(equalTo: picture.centerYAnchor),
            nameLabel.leadingAnchor.constraint(equalTo: picture.leadingAnchor, constant: 16),
            nameLabel.trailingAnchor.constraint(equalTo: picture.trailingAnchor, constant: -16),
            timeLabel.topAnchor.constraint(equalTo: picture.bottomAnchor, constant: 14),
            timeLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.topAnchor.constraint(equalTo: timeLabel.bottomAnchor, constant: 2),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            titleLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        let hold = TileLongPress.makeRecognizer(target: self, action: #selector(held))
        addGestureRecognizer(hold)
        addGestureRecognizer(TileLongPress.makeSelectTap(target: self, action: #selector(open), yieldingTo: hold))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var canBecomeFocused: Bool { program != nil }

    func show(_ program: UnifiedProgram, on channel: UnifiedChannel) {
        guard program != self.program else { return }
        self.program = program
        timeLabel.text = program.startTime.formatted(date: .omitted, time: .shortened)
        titleLabel.text = program.displayTitle
        accessibilityLabel = [timeLabel.text, program.displayTitle].compactMap(\.self).joined(separator: ", ")
        picture.image = nil
        nameLabel.text = channel.plainName
        nameLabel.isHidden = false
        pictureTask?.cancel()
        guard let url = EPGImageClassifier.shared.wideArt(for: program) else { return }
        pictureTask = Task { [weak self] in
            // A sweep down the channels does not load every picture.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let image = await ImageCacheManager.shared.image(for: url, quality: .thumb),
                  let self, !Task.isCancelled else { return }
            picture.image = image
            nameLabel.isHidden = true
        }
    }

    @objc private func open() {
        if let program { onOpen?(program, convert(bounds, to: nil)) }
    }

    @objc private func held(_ recognizer: UILongPressGestureRecognizer) {
        if recognizer.state == .began { open() }
    }

    override func accessibilityActivate() -> Bool {
        open()
        return true
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let focused = context.nextFocusedView === self
        coordinator.addCoordinatedAnimations {
            self.picture.layer.borderWidth = focused ? 5 : 0
            self.transform = focused && !UIAccessibility.isReduceMotionEnabled ? CGAffineTransform(scaleX: 1.06, y: 1.06) : .identity
        }
    }
}
