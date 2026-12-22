// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

final class AirPlayPictureTests: XCTestCase {
    private let tv = AirPlayPicture.Route(id: "tv", name: "Living Room")
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: "AirPlayPictureTests")
        defaults.removePersistentDomain(forName: "AirPlayPictureTests")
    }

    func test_noRouteKeepsThePictureHere() {
        let picture = AirPlayPicture(defaults: defaults)
        XCTAssertEqual(picture.screen(route: nil, pictureStaysHere: false, canMove: false, isExternal: false), .thisDevice)
    }

    func test_aSpeakerPlayingAnOrdinaryTitleLeavesThePictureHere() {
        let picture = AirPlayPicture(defaults: defaults)
        XCTAssertEqual(picture.screen(route: tv, pictureStaysHere: false, canMove: false, isExternal: false), .thisDevice)
    }

    func test_aKnownTVKeepsThePictureWhileItsItemIsReplaced() {
        var picture = AirPlayPicture(defaults: defaults)
        picture.noteShowsVideo(tv)
        XCTAssertEqual(picture.screen(route: tv, pictureStaysHere: false, canMove: false, isExternal: false),
                       .receiver(name: "Living Room"))
    }

    func test_anUnknownReceiverIsOfferedThePictureOnlyWhenItCanMove() {
        let picture = AirPlayPicture(defaults: defaults)
        XCTAssertEqual(picture.screen(route: tv, pictureStaysHere: true, canMove: true, isExternal: false),
                       .soundOnly(name: "Living Room", canMove: true))
        XCTAssertEqual(picture.screen(route: tv, pictureStaysHere: true, canMove: false, isExternal: false),
                       .soundOnly(name: "Living Room", canMove: false))
    }

    func test_aTVIsRememberedAtTheNextLaunch() {
        var picture = AirPlayPicture(defaults: defaults)
        picture.noteShowsVideo(tv)
        XCTAssertTrue(AirPlayPicture(defaults: defaults).showsVideo(tv))
    }
}
