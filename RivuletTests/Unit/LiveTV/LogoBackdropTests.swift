// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import CoreGraphics
import XCTest
@testable import Rivulet

final class LogoBackdropTests: XCTestCase {
    func test_darkInkTakesALightTile_whiteInkADarkOne() {
        XCTAssertEqual(LogoBackdrop(for: logo([0, 0, 0])), .light)
        XCTAssertEqual(LogoBackdrop(for: logo([1, 1, 1])), .dark)
    }

    func test_aColoredDotDoesNotHideADarkLogo() {
        XCTAssertEqual(LogoBackdrop(for: logo([0.1, 0.1, 0.1], dot: [0, 0.5, 1])), .light)
        XCTAssertEqual(LogoBackdrop(for: logo([1, 0, 0])), .dark)
    }

    /// A mark on a transparent ground, with a smaller dot in its corner.
    private func logo(_ ink: [CGFloat], dot: [CGFloat]? = nil) -> CGImage {
        let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: ink[0], green: ink[1], blue: ink[2], alpha: 1)
        context.fill(CGRect(x: 16, y: 16, width: 32, height: 32))
        if let dot {
            context.setFillColor(red: dot[0], green: dot[1], blue: dot[2], alpha: 1)
            context.fill(CGRect(x: 16, y: 16, width: 12, height: 12))
        }
        return context.makeImage()!
    }
}
