// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import CoreGraphics
import Foundation
import QuartzCore

/// The launch splash: the app icon's mosaic (`LaunchMosaic`) puts itself together. It opens on the icon's
/// background (the launch screen shows the same colour, so the hand-over is invisible), the small tiles
/// slide in one after another, the amber screen lands and its play triangle opens. The finished icon
/// stays while Home loads, and zooms away into Home once Home is ready.
///
/// One layer tree for every app. The host view (tvOS `LaunchSplashView`, iOS `IOSLaunchSplashView`,
/// Mac `MacLaunchSplashView`) adds `layer` and calls `layout(in:)` from its own layout pass. The tree
/// assumes a top-left origin.
///
/// Core Animation only, no display link and no SwiftUI animation: the splash is up while launch keeps
/// the main thread busiest, and these animations run in the render server, so they hold their pace
/// through it.
@MainActor
final class LaunchSplashAnimation {

    #if DEBUG
    /// `RIVULET_SPLASH=1` shows the launch splash in a debug build; `RIVULET_SPLASH=hold` keeps it up.
    /// A home-screen launch has no environment, so a debug build on a device reads the same key from
    /// its Info.plist.
    nonisolated static let isWanted = debugSetting != nil
    nonisolated static let holdsForDebug = debugSetting == "hold"
    private nonisolated static var debugSetting: String? {
        ProcessInfo.processInfo.environment["RIVULET_SPLASH"]
            ?? Bundle.main.object(forInfoDictionaryKey: "RIVULET_SPLASH") as? String
    }
    #else
    nonisolated static let isWanted = true
    nonisolated static let holdsForDebug = false
    #endif

    enum Timing {
        /// One piece's move: when it starts after the first frame, and how long it takes.
        struct Move {
            let start: CFTimeInterval
            let duration: CFTimeInterval
            var end: CFTimeInterval { start + duration }
        }

        /// The small tiles, in `LaunchMosaic.tiles` order.
        static let tiles = LaunchMosaic.tiles.indices.map { Move(start: 0.02 + 0.045 * Double($0), duration: 0.2) }
        static let screen = Move(start: 0.2, duration: 0.2)
        static let play = Move(start: 0.33, duration: 0.17)
        /// The mosaic is whole. An exit asked for sooner waits for this, so it bounds what the splash can
        /// add to a launch.
        static let assembled = play.end
        /// The whole mosaic's fade under Reduce Motion.
        static let reducedFade = Move(start: 0.05, duration: 0.35)
        /// Home is ready when the exit starts, so it is short.
        static let exit: CFTimeInterval = 0.2
    }

    private enum Layout {
        /// The mosaic's largest size, in screen heights and widths.
        static let maxHeight: CGFloat = 0.36
        static let maxWidth: CGFloat = 0.5
        /// How far a tile slides, in canvas units.
        static let slide: CGFloat = 110
        /// The size the screen lands from: any larger and it would cross the tiles around it.
        static let screenScale: CGFloat = 1.12
        static let exitScale: CGFloat = 1.12
    }

    /// The root of the splash; fading it out shows what is behind.
    let layer = CALayer()
    /// Fills the splash, so the exit zooms the mosaic about the middle of the screen.
    private let logo = CALayer()
    /// The icon's canvas in its own units, scaled to fit: a resize moves nothing inside it.
    private let canvas = CALayer()
    private let tiles = LaunchMosaic.tiles.map(LaunchSplashAnimation.layer(for:))
    private let screen = LaunchSplashAnimation.layer(for: LaunchMosaic.screen)
    private let play = CAShapeLayer()
    private let reduceMotion: Bool
    /// Called once the entrance has played.
    var onAssembled: () -> Void = {}

    private var hasStarted = false
    private var isFinishing = false

    /// - Parameter reduceMotion: fades the finished mosaic in instead of assembling it.
    init(reduceMotion: Bool) {
        self.reduceMotion = reduceMotion
        layer.backgroundColor = LaunchMosaic.background
        layer.masksToBounds = true
        layer.addSublayer(logo)
        canvas.bounds = CGRect(origin: .zero, size: LaunchMosaic.canvas)
        logo.addSublayer(canvas)
        for piece in tiles + [screen] { canvas.addSublayer(piece) }

        // The triangle shows the background through the screen. Its stroke rounds the corners.
        let triangle = CGMutablePath()
        triangle.addLines(between: LaunchMosaic.play)
        triangle.closeSubpath()
        let box = triangle.boundingBox.insetBy(dx: -LaunchMosaic.playRounding, dy: -LaunchMosaic.playRounding)
        play.frame = box
        var toBox = CGAffineTransform(translationX: -box.minX, y: -box.minY)
        play.path = triangle.copy(using: &toBox)
        play.fillColor = LaunchMosaic.background
        play.strokeColor = LaunchMosaic.background
        play.lineWidth = LaunchMosaic.playRounding * 2
        play.lineJoin = .round
        canvas.addSublayer(play)
    }

    private static func layer(for tile: LaunchMosaic.Tile) -> CALayer {
        let layer = CALayer()
        layer.frame = tile.frame
        layer.cornerRadius = tile.radius
        // The icon's corners are plain arcs; left alone, the system draws them continuous.
        layer.cornerCurve = .circular
        layer.backgroundColor = tile.color
        return layer
    }

    /// Fits the splash to `bounds` (the host's own bounds) and, the first time, starts it.
    /// Call from every layout pass: a rotation or a window resize re-fits it in place.
    func layout(in bounds: CGRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = bounds
        // Not `frame`: the exit zooms this layer.
        logo.bounds = CGRect(origin: .zero, size: bounds.size)
        logo.position = CGPoint(x: bounds.width / 2, y: bounds.height / 2)
        canvas.position = logo.position
        let scale = min(bounds.height * Layout.maxHeight / LaunchMosaic.bounds.height,
                        bounds.width * Layout.maxWidth / LaunchMosaic.bounds.width)
        canvas.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        CATransaction.commit()

        guard !hasStarted, !isFinishing else { return }
        hasStarted = true
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in self?.onAssembled() }
        start()
        CATransaction.commit()
    }

    // MARK: - Entrance

    /// Every animation here is timed from the commit that first puts the splash on
    /// screen, not from this layout. Launch can hold the main thread between the two
    /// (0.75 s on a cold simulator launch), and a clock started at layout had spent
    /// half the entrance before the first frame showed.
    private func start() {
        guard !reduceMotion else {
            canvas.add(animation("opacity", from: 0, Timing.reducedFade), forKey: "fade")
            return
        }
        for (tile, move) in zip(tiles, Timing.tiles) {
            tile.add(animation("position", from: slideStart(of: tile), move), forKey: "slide")
            tile.add(animation("opacity", from: 0, move), forKey: "fade")
        }
        screen.add(animation("transform.scale", from: Layout.screenScale, Timing.screen), forKey: "land")
        screen.add(animation("opacity", from: 0, Timing.screen), forKey: "fade")
        play.add(animation("transform.scale", from: 0, Timing.play), forKey: Self.lastMove)
    }

    /// The entrance's last animation: it carries the clock `finish` reads.
    private static let lastMove = "open"

    /// A tile slides in from the side of the mosaic it sits on.
    private func slideStart(of tile: CALayer) -> CGPoint {
        let isRightColumn = tile.frame.maxY <= LaunchMosaic.screen.frame.maxY
        return CGPoint(x: tile.position.x + (isRightColumn ? Layout.slide : 0),
                       y: tile.position.y + (isRightColumn ? 0 : Layout.slide))
    }

    /// `keyPath` from `value` to where the layer rests.
    private func animation(_ keyPath: String, from value: Any, _ move: Timing.Move) -> CAAnimation {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = value
        animation.duration = move.duration
        animation.fillMode = .backwards
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        return after(move.start, animation)
    }

    /// `animation`, starting `delay` seconds after the commit that carries it: a group
    /// with no begin time is stamped with its commit's time, and its child is offset in it.
    private func after(_ delay: CFTimeInterval, _ animation: CAAnimation) -> CAAnimation {
        animation.beginTime = delay
        let group = CAAnimationGroup()
        group.animations = [animation]
        group.duration = delay + animation.duration
        group.fillMode = .backwards
        return group
    }

    // MARK: - Exit

    /// Plays the exit, then calls `completion`. A mosaic still coming together finishes first; that is
    /// at most `Timing.assembled`, and only on a launch that was ready that fast. A finish before its
    /// first tile has moved (signed out, a profile to choose) leaves at once: there is nothing on screen
    /// yet but the launch screen's background.
    func finish(completion: @escaping () -> Void) {
        guard !isFinishing else { return }
        isFinishing = true
        let now = layer.convertTime(CACurrentMediaTime(), from: nil)
        var begin = now
        if let stamped = play.animation(forKey: Self.lastMove)?.beginTime, stamped > 0,
           now >= stamped + Timing.tiles[0].start {
            begin = max(now, stamped + Timing.assembled)
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        if !reduceMotion {
            let zoom = CABasicAnimation(keyPath: "transform.scale")
            zoom.fromValue = 1
            zoom.toValue = Layout.exitScale
            zoom.duration = Timing.exit
            zoom.beginTime = begin
            zoom.fillMode = .both
            zoom.isRemovedOnCompletion = false
            zoom.timingFunction = CAMediaTimingFunction(name: .easeIn)
            logo.add(zoom, forKey: "exit")
        }
        let fadeOut = CABasicAnimation(keyPath: "opacity")
        fadeOut.fromValue = 1
        fadeOut.toValue = 0
        fadeOut.duration = Timing.exit
        fadeOut.beginTime = begin
        fadeOut.fillMode = .both
        fadeOut.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fadeOut, forKey: "exit")
        layer.opacity = 0
        CATransaction.commit()
    }
}
