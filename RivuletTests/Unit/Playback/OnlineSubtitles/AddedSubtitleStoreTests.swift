// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class AddedSubtitleStoreTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "added-\(UUID().uuidString)")
    private lazy var store = AddedSubtitleStore(directory: directory)
    private var reopened: AddedSubtitleStore { AddedSubtitleStore(directory: directory) }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }

    private let file = SubtitleFile(name: "a.srt", format: .srt, data: srt())

    func test_keepsTheFileAndThePickForTheNextTime() throws {
        let added = try store.add(file, name: "Dune.fr", language: "fr", to: "emby|1/2")
        let title = reopened.title("emby|1/2")
        XCTAssertEqual(title.files, [added])
        XCTAssertEqual(title.selected, added.id)
        XCTAssertEqual(try Data(contentsOf: reopened.url(of: added, in: "emby|1/2")), srt())
        XCTAssertTrue(reopened.title("emby|3").files.isEmpty)
    }

    func test_theSameOnlineSubtitleIsKeptOnce() throws {
        let online = OnlineSubtitle(source: .subdl, fileID: "1", language: "fr")
        let first = try store.add(file, name: "a", language: "fr", from: online, to: "k")
        store.select(nil, in: "k")
        XCTAssertEqual(try store.add(file, name: "a", language: "fr", from: online, to: "k"), first)
        XCTAssertEqual(store.title("k").files.count, 1)
        XCTAssertEqual(store.title("k").selected, first.id)
    }

    func test_vobSubFilesStaySideBySide() throws {
        let added = try store.add(SubtitleFile(name: "a.idx", format: .idx, data: Data([1]), pictures: Data([2])), name: "a", language: nil, to: "k")
        let index = store.url(of: added, in: "k")
        XCTAssertEqual(try Data(contentsOf: index.deletingPathExtension().appendingPathExtension("sub")), Data([2]))
    }

    func test_removeDeletesItsFiles() throws {
        let added = try store.add(file, name: "a", language: "fr", to: "k")
        let url = store.url(of: added, in: "k")
        store.remove(added.id, from: "k")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(reopened.title("k"), .init())
    }

    func test_aMissingFileIsForgotten() throws {
        let added = try store.add(file, name: "a", language: "fr", to: "k")
        try FileManager.default.removeItem(at: store.url(of: added, in: "k"))
        XCTAssertEqual(reopened.title("k"), .init())
    }
}
