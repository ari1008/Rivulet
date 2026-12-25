// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// A channel's logo in a disc, ringed by how much of its programme has aired.
final class ChannelRingView: UIView {
    private let disc = UIView()
    private let logoView = UIImageView()
    /// Stands in for a logo that does not load.
    private let nameLabel = UILabel()
    private let track = CAShapeLayer()
    private let fill = CAShapeLayer()
    private var logos: [URL]?
    private var logoTask: Task<Void, Never>?

    init(size: CGFloat) {
        super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
        let line = size * 0.06
        disc.frame = bounds.insetBy(dx: line, dy: line)
        disc.layer.cornerRadius = disc.bounds.width / 2
        disc.clipsToBounds = true
        logoView.contentMode = .scaleAspectFit
        logoView.frame = disc.bounds.insetBy(dx: size * 0.16, dy: size * 0.16)
        nameLabel.frame = disc.bounds.insetBy(dx: size * 0.1, dy: size * 0.1)
        nameLabel.font = .systemFont(ofSize: size * 0.26, weight: .heavy)
        nameLabel.textColor = AppColors.onProminent
        nameLabel.textAlignment = .center
        nameLabel.numberOfLines = 2
        nameLabel.adjustsFontSizeToFitWidth = true
        nameLabel.minimumScaleFactor = 0.4
        addSubview(disc)
        disc.addSubview(logoView)
        disc.addSubview(nameLabel)

        let circle = UIBezierPath(arcCenter: CGPoint(x: size / 2, y: size / 2), radius: (size - line) / 2,
                                  startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: true)
        for (shape, color) in [(track, AppColors.progressTrack), (fill, AppColors.progress)] {
            shape.path = circle.cgPath
            shape.fillColor = nil
            shape.strokeColor = color.cgColor
            shape.lineWidth = line
            layer.addSublayer(shape)
        }
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: size), heightAnchor.constraint(equalToConstant: size)])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// `progress` is nil when the guide says nothing: the ring stays grey.
    func show(_ station: Station, progress: Double?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.strokeEnd = progress ?? 0
        CATransaction.commit()
        guard station.logos != logos || logos?.isEmpty == true else { return }
        logos = station.logos
        logoView.image = nil
        nameLabel.text = station.channel.plainName
        nameLabel.isHidden = false
        disc.backgroundColor = AppColors.text
        logoTask?.cancel()
        logoTask = Task { [weak self] in
            guard let logo = await station.loadLogo(quality: .logo) else { return }
            let backdrop = await Self.backdrop(of: logo)
            guard let self, !Task.isCancelled else { return }
            logoView.image = logo
            nameLabel.isHidden = true
            disc.backgroundColor = backdrop == .dark ? AppColors.surface : AppColors.text
        }
    }

    @concurrent private static func backdrop(of logo: UIImage) async -> LogoBackdrop {
        logo.cgImage.map(LogoBackdrop.init) ?? .dark
    }
}
