// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class ConvertedDownloadRulesTests: XCTestCase {
    private func record() -> DownloadRecord {
        DownloadRecord(providerID: "emby:srv", itemID: "1", quality: "original", state: .completed,
                       item: DownloadFixtures.item("1", kind: .movie, providerID: "emby:srv"), metadata: PlexMetadata(ratingKey: "1"))
    }

    func test_quality_aFileAlreadyAsSmallIsDownloadedAsItIs() {
        XCTAssertEqual(DownloadRules.quality(asked: "4000", sourceKbps: 9000).rawValue, "4000")
        XCTAssertEqual(DownloadRules.quality(asked: "4000", sourceKbps: 4000), .original)
        XCTAssertEqual(DownloadRules.quality(asked: "4000", sourceKbps: nil).rawValue, "4000")
        XCTAssertEqual(DownloadRules.quality(asked: "original", sourceKbps: 9000), .original)
    }

    /// A record written before conversions beside Plex existed still opens.
    func test_record_withoutAConversionStillDecodes() throws {
        var stored = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(record())) as? [String: Any])
        stored["conversion"] = nil
        let read = try JSONDecoder().decode(DownloadRecord.self, from: JSONSerialization.data(withJSONObject: stored))
        XCTAssertNil(read.conversion)
        XCTAssertFalse(read.isOnServerQueue)
    }
}
