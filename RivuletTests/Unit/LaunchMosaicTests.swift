// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

//
//  LaunchMosaicTests.swift
//  RivuletTests
//
//  The launch splash's mosaic is the app icon's, and it comes together in time.
//

import UIKit
import XCTest
@testable import Rivulet

@MainActor
final class LaunchMosaicTests: XCTestCase {

    private var pieces: [LaunchMosaic.Tile] { LaunchMosaic.tiles + [LaunchMosaic.screen] }

    func test_theMosaicIsCentredOnItsCanvas() {
        XCTAssertEqual(LaunchMosaic.bounds, CGRect(x: 182, y: 182, width: 660, height: 660))
        XCTAssertEqual(LaunchMosaic.bounds.midX, LaunchMosaic.canvas.width / 2)
        XCTAssertEqual(LaunchMosaic.bounds.midY, LaunchMosaic.canvas.height / 2)
    }

    func test_noTileTouchesAnother() {
        for (index, piece) in pieces.enumerated() {
            for other in pieces.dropFirst(index + 1) {
                XCTAssertFalse(piece.frame.insetBy(dx: -27, dy: -27).intersects(other.frame), "\(piece.frame) \(other.frame)")
            }
        }
    }

    func test_thePlayTriangleSitsInsideTheScreen() {
        for corner in LaunchMosaic.play {
            XCTAssertTrue(LaunchMosaic.screen.frame.insetBy(dx: LaunchMosaic.playRounding, dy: LaunchMosaic.playRounding)
                .contains(corner))
        }
    }

    /// `Scripts/app-icon.py` holds the same numbers; this catches one changing without the other.
    func test_theIconArtShowsTheSameMosaic() throws {
        let icon = try Pixels(XCTUnwrap(UIImage(named: "AppIconArt-standard")?.cgImage))
        // The art is 514 px of canvas, centred on the picture.
        let scale = 514 / LaunchMosaic.canvas.width
        func assertColor(_ color: CGColor, at point: CGPoint, line: UInt = #line) throws {
            let x = CGFloat(icon.width) / 2 + (point.x - LaunchMosaic.canvas.width / 2) * scale
            let y = CGFloat(icon.height) / 2 + (point.y - LaunchMosaic.canvas.height / 2) * scale
            let expected = try XCTUnwrap(color.components).prefix(3).map { $0 * 255 }
            for (found, wanted) in zip(icon.rgb(x: Int(x), y: Int(y)), expected) {
                XCTAssertEqual(CGFloat(found), wanted, accuracy: 3, "at \(point)", line: line)
            }
        }
        for piece in pieces {
            // Just inside each side, and just outside it: the tile starts and ends where the icon's does.
            for (dx, dy) in [(-1.0, 0.0), (1.0, 0.0), (0.0, -1.0), (0.0, 1.0)] {
                func edge(_ offset: CGFloat) -> CGPoint {
                    CGPoint(x: piece.frame.midX + dx * (piece.frame.width / 2 + offset),
                            y: piece.frame.midY + dy * (piece.frame.height / 2 + offset))
                }
                try assertColor(piece.color, at: edge(-8))
                try assertColor(LaunchMosaic.background, at: edge(8))
            }
        }
        for corner in LaunchMosaic.play { try assertColor(LaunchMosaic.background, at: corner) }
    }

    func test_theTilesArriveOneAfterAnotherThenTheScreenThenPlay() {
        typealias Timing = LaunchSplashAnimation.Timing
        XCTAssertEqual(Timing.tiles.count, LaunchMosaic.tiles.count)
        let moves = Timing.tiles + [Timing.screen, Timing.play]
        for (earlier, later) in zip(moves, moves.dropFirst()) {
            XCTAssertLessThan(earlier.start, later.start)
            XCTAssertLessThan(earlier.end, later.end)
        }
        XCTAssertEqual(Timing.assembled, moves.map(\.end).max())
    }

    /// A launch that is ready at once waits for the entrance, so it must stay short.
    func test_theSplashAddsNoMoreThanSevenTenthsOfASecond() {
        typealias Timing = LaunchSplashAnimation.Timing
        XCTAssertLessThanOrEqual(Timing.assembled, 0.5 + 1e-9)
        XCTAssertLessThanOrEqual(Timing.assembled + Timing.exit, 0.7 + 1e-9)
        XCTAssertLessThan(Timing.reducedFade.end, Timing.assembled)
    }

    /// The bytes of an image, as sRGB.
    private struct Pixels {
        let width: Int, height: Int
        private var bytes: [UInt8]

        init(_ image: CGImage) throws {
            width = image.width
            height = image.height
            bytes = [UInt8](repeating: 0, count: width * height * 4)
            let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
            let (width, height) = (width, height)
            try bytes.withUnsafeMutableBytes { buffer in
                let context = try XCTUnwrap(CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
        }

        func rgb(x: Int, y: Int) -> [UInt8] { Array(bytes[(y * width + x) * 4 ..< (y * width + x) * 4 + 3]) }
    }
}
