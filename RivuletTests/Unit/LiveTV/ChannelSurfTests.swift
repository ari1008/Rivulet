// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class ChannelSurfTests: XCTestCase {
    private let lineup = [
        channel("TF1 HD", in: "FRANCE"), channel("TF1 4K", in: "FRANCE"), channel("France 2", in: "FRANCE"),
        channel("ESPN", in: "US"), channel("M6", in: "FRANCE"),
    ]

    func testAChannelOpenedAloneLeafsThroughItsFolder() {
        var surf = ChannelSurf(from: lineup[2], in: lineup)
        XCTAssertEqual(surf.step(forward: true)?.name, "M6")
        XCTAssertEqual(surf.step(forward: false)?.name, "France 2")
    }

    func testCopiesOfTheSameStationArePassedOver() {
        var surf = ChannelSurf(from: lineup[0], in: lineup)
        XCTAssertEqual(surf.step(forward: true)?.name, "France 2")
    }

    func testBothEndsMeet() {
        var surf = ChannelSurf(from: lineup[4], in: lineup)
        XCTAssertEqual(surf.step(forward: true)?.name, "TF1 HD")
        XCTAssertEqual(surf.step(forward: false)?.name, "M6")
    }

    func testThePageItWasOpenedFromComesFirst() {
        var surf = ChannelSurf(from: lineup[2], on: [lineup[3], lineup[2]], in: lineup)
        XCTAssertEqual(surf.step(forward: true)?.name, "ESPN")
    }

    func testAChannelShownTwiceDoesNotTrapTheViewer() {
        let page = [lineup[2], lineup[3], lineup[2], lineup[4]]
        var surf = ChannelSurf(from: lineup[3], on: page, in: lineup)
        XCTAssertEqual(surf.step(forward: true)?.name, "M6")
    }

    func testAChannelAloneHasNoNeighbour() {
        var surf = ChannelSurf(from: lineup[3], in: lineup)
        XCTAssertNil(surf.step(forward: true))
        var gone = ChannelSurf(from: lineup[3], in: [])
        XCTAssertNil(gone.step(forward: false))
    }

    func testCopiesSideBySideAreOneStationToPickFrom() {
        let stations = ChannelSurf(from: lineup[0], in: lineup).stations()
        XCTAssertEqual(stations.map(\.name), ["TF1 HD", "France 2", "M6"])
        XCTAssertEqual(stations[0].copies.map(\.name), ["TF1 HD", "TF1 4K"])
    }

    func testOnlyTheChannelsNearbyAreToPickFrom() {
        XCTAssertEqual(ChannelSurf(from: lineup[2], in: lineup).stations(within: 1).map(\.name), ["TF1 4K", "France 2", "M6"])
        XCTAssertEqual(ChannelSurf(from: lineup[2], in: []).stations(), [])
    }

    func testALockedChannelIsNotToPickFrom() {
        let stations = ChannelSurf(from: lineup[0], in: lineup).stations { $0.name == "France 2" || $0.name == "TF1 HD" }
        XCTAssertEqual(stations.map(\.name), ["TF1 4K", "M6"])
    }

    func testAPickInTheListMovesThePlace() {
        var surf = ChannelSurf(from: lineup[0], in: lineup)
        XCTAssertTrue(surf.move(to: lineup[2]))
        XCTAssertFalse(surf.move(to: lineup[3]))
        XCTAssertEqual(surf.step(forward: true)?.name, "M6")
    }
}

private func channel(_ name: String, in folder: String) -> UnifiedChannel {
    UnifiedChannel(id: name, sourceType: .xtream, sourceId: "a", name: name, groupTitle: folder)
}
