// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// The channels under the Apple TV player's pills.
@MainActor
final class LiveChannelStripTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)

    private func channel(_ name: String) -> UnifiedChannel {
        UnifiedChannel(id: name, sourceType: .genericM3U, sourceId: "a", channelNumber: nil, name: name, callSign: nil,
                       logoURL: nil, streamURL: nil, tvgId: nil, groupTitle: nil, isHD: false)
    }

    private func rail(with footer: UIView) -> PlayerRailView {
        let height = PlayerRailView.railHeight + PlayerRailView.footerRoom(LiveChannelStripView.height)
        let rail = PlayerRailView()
        rail.frame = CGRect(x: 0, y: screen.height - height, width: screen.width, height: height)
        rail.setFooter(footer, height: LiveChannelStripView.height)
        rail.layoutIfNeeded()
        return rail
    }

    func test_theStrip_fitsUnderThePills() {
        let strip = LiveChannelStripView()
        let rail = rail(with: strip)
        XCTAssertGreaterThan(strip.frame.minY, rail.pillRowView.frame.maxY)
        XCTAssertLessThan(strip.frame.maxY, rail.bounds.height)
        XCTAssertEqual(strip.frame.height, LiveChannelStripView.height)
    }

    func test_anotherCopyOfAStation_keepsItsCardAsTheCurrentOne() {
        let copies = [channel("One HD"), channel("One 4K")]
        let stations = [Station(channel("Two")), Station(id: "One HD", name: "One HD", copies: copies, logos: [])]
        let strip = LiveChannelStripView(frame: CGRect(x: 0, y: 0, width: 1920, height: LiveChannelStripView.height))
        strip.show(stations, current: copies[1])
        XCTAssertEqual(strip.indexPathForPreferredFocusedView(in: UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout()))?.item, 1)
    }

    func test_thePane_takesTheStripOutOfFocus() {
        let strip = LiveChannelStripView()
        let rail = rail(with: strip)
        let motion = UIViewPropertyAnimator(duration: 0, curve: .linear)
        rail.setPaneLift(300, motion: motion)
        XCTAssertFalse(strip.isUserInteractionEnabled)
        rail.setPaneLift(nil, motion: motion)
        XCTAssertTrue(strip.isUserInteractionEnabled)
    }

    func test_captions_clearTheTallerRail() {
        func captionBottom(extension room: CGFloat) -> CGFloat {
            let model = SubtitleModel()
            let overlay = CaptionOverlayView(model: model, style: .default, videoSize: screen.size, heightUnits: 0)
            overlay.railExtension = room
            overlay.setControlsVisible(true, animated: false)
            overlay.frame = screen
            model.update(cues: [AetherSubtitleCue(id: 1, startTime: 0, endTime: 10, body: .text("Caption"))])
            overlay.layoutIfNeeded()
            return overlay.subviews.first { !($0 is ASSOverlayView) }?.frame.maxY ?? 0
        }
        XCTAssertEqual(captionBottom(extension: 0) - captionBottom(extension: 100), 100, accuracy: 0.5)
    }
}
