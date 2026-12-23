// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

//
//  SubtitleAdjustments.swift
//  Rivulet
//
//  Subtitle delay and height steppers for the VOD and Live TV Subtitles panels.
//  Delay is sticky per media (ratingKey or channel id). Height is one global offset
//  from AVPlayer's position (#461), and does not move a cue that carries its own placement.
//

import Foundation
import CoreGraphics

enum SubtitleAdjustments {

    // MARK: - Delay (per media, shared with iOS: `SubtitleDelay`)

    static let delayStep = SubtitleDelay.step
    static let maxDelay = SubtitleDelay.max

    /// Stored delay for a media key ("plex:<ratingKey>" / "live:<channelId>").
    static func delay(forKey key: String) -> Double { SubtitleDelay.value(forKey: key) }
    static func setDelay(_ value: Double, forKey key: String) { SubtitleDelay.set(value, forKey: key) }
    static func roundedDelay(_ value: Double) -> Double { SubtitleDelay.rounded(value) }
    static func formattedDelay(_ value: Double) -> String { SubtitleDelay.formatted(value) }

    // MARK: - Height (global)

    /// Height offset in UNITS (positive = subtitles sit higher). 0 is AVPlayer's position.
    /// The rule is `CaptionHeight`, shared with iOS and Mac.
    static var heightUnits: Int {
        get { CaptionHeight.units }
        set { CaptionHeight.units = newValue }
    }

    // MARK: - Rail clearance

    /// The rail's TOP edge measured from the bottom of the SCREEN: the rail
    /// spans the screen's bottom `PlayerRailView.railHeight` (340) points.
    static let railTopFromScreenBottom: CGFloat = 340

    /// The margin a resting cue box keeps off the picture bottom, as a fraction of
    /// picture height. Measured against AVKit (tvOS 27), the same for every style.
    static let bottomMarginFraction: CGFloat = 0.05

    /// The margin a cue box keeps off the rail top while the rail is up. AVKit's
    /// lift is a constant, the same for every style, picture shape and caption
    /// size (measured, tvOS 27 sim).
    static let railMargin: CGFloat = 22

    /// The lowest a caption may sit while the rail is showing. Lives here
    /// because BOTH overlays need it and they must agree: captions should not
    /// change height when a title falls back from the engine to the HLS route.
    /// How much higher AVKit sets captions while an info pane is open: 34pt above
    /// the risen pills (measured in the tvOS 27 sim, where the pills rose 334 and
    /// captions 116). Derived, so it follows the pane's rise.
    static let paneLift: CGFloat = PlayerRailPanelView.risenPillTop + 34 - controlsFloor

    static let controlsFloor: CGFloat = railTopFromScreenBottom + railMargin

    /// "0", "+3", "-2" — the stepper's centre label.
    static func formattedHeight(_ units: Int) -> String { CaptionHeight.formatted(units) }

    /// Extra bottom padding for the default caption band, from the stored units.
    static func heightOffset(forUnits units: Int) -> CGFloat { CaptionHeight.offset(forUnits: units) }
}
