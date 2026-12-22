// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class ChannelVariantsTests: XCTestCase {
    private func channel(_ name: String, folder: String = "F", guide: String? = nil) -> UnifiedChannel {
        UnifiedChannel(id: "\(folder)/\(name)", sourceType: .xtream, sourceId: "s", name: name, tvgId: guide, groupTitle: folder)
    }

    private func names(_ channel: UnifiedChannel, _ all: [UnifiedChannel]) -> [String] {
        ChannelVariants.variants(of: channel, in: all).map(\.name)
    }

    func test_copiesComeFromEveryFolderBestFirst() {
        let all = [channel("FR: TF1 HD", folder: "TNT HD"), channel("FR| TF1 4K", folder: "TNT 4K"),
                   channel("FR: TF1", folder: "TNT"), channel("FR: TF1 FHD", folder: "TNT FHD"), channel("FR: M6 HD")]
        XCTAssertEqual(names(all[0], all), ["FR| TF1 4K", "FR: TF1 FHD", "FR: TF1 HD", "FR: TF1"])
    }

    func test_equalQualitiesKeepTheLineupsOrder() {
        let all = [channel("FR: M6 HD", folder: "B"), channel("FR: M6 HD", folder: "A")]
        XCTAssertEqual(ChannelVariants.variants(of: all[1], in: all).map(\.groupTitle), ["B", "A"])
    }

    func test_anotherCountrysStationIsNotACopy() {
        let all = [channel("FR: EUROSPORT 1 HD"), channel("DE: EUROSPORT 1 FHD"), channel("EUROSPORT 1 4K", guide: "Eurosport1.de"),
                   channel("EUROSPORT 1 SD")]
        XCTAssertEqual(names(all[0], all), ["FR: EUROSPORT 1 HD", "EUROSPORT 1 SD"])
    }

    func test_aTimeshiftIsNotACopy() {
        let all = [channel("FR: TF1 HD"), channel("FR: TF1 +1 HD")]
        XCTAssertEqual(names(all[0], all), ["FR: TF1 HD"])
    }
}
