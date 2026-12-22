// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import CoreGraphics

/// The shade a transparent logo reads best on.
nonisolated enum LogoBackdrop: Sendable {
    case light, dark

    /// Light under a logo with more dark ink than white ink. Colors read on both, so they do not count.
    init(for logo: CGImage) {
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(logo, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard isDrawn else { self = .dark; return }
        var darkInk = 0, whiteInk = 0
        for pixel in stride(from: 0, to: pixels.count, by: 4) where pixels[pixel + 3] > 128 {
            let channels = pixels[pixel..<pixel + 3]
            if channels.max()! < 80 { darkInk += 1 } else if channels.min()! > 200 { whiteInk += 1 }
        }
        self = darkInk > whiteInk ? .light : .dark
    }
}
