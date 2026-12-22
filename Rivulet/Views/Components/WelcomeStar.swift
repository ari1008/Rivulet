// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import CoreGraphics
import Foundation
import QuartzCore

/// The stars in the setup landing's sky (`WelcomeGlowView`).
@MainActor
enum WelcomeStar {
    /// A hot core that falls off quickly, with no wide halo. Drawn at 48 px for any star up to 24 pt.
    static let image: CGImage? = {
        let side = 48
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let colors = [CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
                      CGColor(srgbRed: 1, green: 0.98, blue: 0.92, alpha: 0.55),
                      CGColor(srgbRed: 1, green: 0.98, blue: 0.92, alpha: 0)] as CFArray
        guard let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.45, 1]) else { return nil }
        let center = CGPoint(x: CGFloat(side) / 2, y: CGFloat(side) / 2)
        context.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                   endCenter: center, endRadius: CGFloat(side) / 2, options: [])
        return context.makeImage()
    }()

    /// A star's slow, endless twinkle, out of step with the others.
    static func addTwinkle(to star: CALayer) {
        let twinkle = CABasicAnimation(keyPath: "opacity")
        twinkle.fromValue = Float.random(in: 0.1...0.3)
        twinkle.toValue = 1
        twinkle.duration = .random(in: 1.4...4)
        twinkle.autoreverses = true
        twinkle.repeatCount = .infinity
        twinkle.beginTime = CACurrentMediaTime() + .random(in: 0...4)
        twinkle.fillMode = .backwards
        twinkle.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        twinkle.isRemovedOnCompletion = false
        star.add(twinkle, forKey: "twinkle")
    }
}
