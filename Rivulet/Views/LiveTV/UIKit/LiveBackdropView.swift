// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// A programme's wide picture, faded into the page on its left and bottom.
final class LiveBackdropView: UIView {
    private let picture = UIImageView()
    private let bottomFade = CAGradientLayer()
    private let sideFade = CAGradientLayer()
    private var url: URL?
    private var loadTask: Task<Void, Never>?
    private var measureTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        picture.alpha = 0
        addSubview(picture)
        let page = AppColors.background
        bottomFade.colors = [page.withAlphaComponent(0).cgColor, page.cgColor]
        bottomFade.locations = [0.45, 1]
        sideFade.colors = [page.cgColor, page.withAlphaComponent(0).cgColor]
        sideFade.startPoint = CGPoint(x: 0, y: 0.5)
        sideFade.endPoint = CGPoint(x: 0.7, y: 0.5)
        picture.layer.addSublayer(sideFade)
        picture.layer.addSublayer(bottomFade)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        picture.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bottomFade.frame = bounds
        sideFade.frame = bounds
        CATransaction.commit()
    }

    /// `other` stands in for a programme with no wide picture.
    func show(_ program: UnifiedProgram?, orElse other: URL? = nil) {
        let art = EPGImageClassifier.shared.wideArt(for: program) ?? other
        load(art)
        measureTask?.cancel()
        // An icon with no declared size shows once it measures wide.
        guard art == nil, let icon = program?.iconURL, EPGImageClassifier.shared.kind(for: icon) == nil else { return }
        measureTask = Task { [weak self] in
            let kind = await EPGImageClassifier.shared.classify(icon) { await ImageCacheManager.shared.image(for: icon)?.size }
            guard let self, !Task.isCancelled, kind == .landscape else { return }
            load(icon)
        }
    }

    /// Crossfades to `url` once focus has settled, so a fast sweep does not load every picture.
    private func load(_ url: URL?) {
        guard url != self.url else { return }
        self.url = url
        loadTask?.cancel()
        guard let url else {
            UIView.animate(withDuration: 0.3) { self.picture.alpha = 0 }
            return
        }
        loadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let image = await ImageCacheManager.shared.image(for: url)
            guard let self, !Task.isCancelled, self.url == url else { return }
            UIView.transition(with: picture, duration: 0.35, options: .transitionCrossDissolve) {
                self.picture.image = image
                self.picture.alpha = image == nil ? 0 : 0.9
            }
        }
    }
}
