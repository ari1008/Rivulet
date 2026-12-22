// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import CoreGraphics

/// The app icon's mosaic, on the icon's 1024 canvas with a top-left origin: an amber screen with a play
/// triangle cut out of it, and four small tiles around it. `Scripts/app-icon.py` draws the icon from the
/// same numbers.
enum LaunchMosaic {
    struct Tile {
        let frame: CGRect
        let radius: CGFloat
        let color: CGColor
    }

    static let canvas = CGSize(width: 1024, height: 1024)
    static let background = color(0x17142A)

    static let screen = Tile(frame: CGRect(x: 182, y: 182, width: 424, height: 424), radius: 64, color: color(0xFFB82E))
    /// Clockwise from the top right, the order they arrive in.
    static let tiles = [
        Tile(frame: CGRect(x: 634, y: 182, width: 208, height: 198), radius: 54, color: color(0x4C86FF)),
        Tile(frame: CGRect(x: 634, y: 408, width: 208, height: 198), radius: 54, color: color(0xF4F1E8)),
        Tile(frame: CGRect(x: 408, y: 634, width: 434, height: 208), radius: 54, color: color(0xFF6A4D)),
        Tile(frame: CGRect(x: 182, y: 634, width: 198, height: 208), radius: 54, color: color(0xF4F1E8)),
    ]
    /// The play triangle's corners; its outline runs `playRounding` outside them.
    static let play = [CGPoint(x: 319, y: 301), CGPoint(x: 487, y: 394), CGPoint(x: 319, y: 487)]
    static let playRounding: CGFloat = 20

    /// The box around every tile.
    static let bounds = tiles.reduce(screen.frame) { $0.union($1.frame) }

    private static func color(_ hex: Int) -> CGColor {
        func channel(_ shift: Int) -> CGFloat { CGFloat(hex >> shift & 0xFF) / 255 }
        return CGColor(srgbRed: channel(16), green: channel(8), blue: channel(0), alpha: 1)
    }
}
