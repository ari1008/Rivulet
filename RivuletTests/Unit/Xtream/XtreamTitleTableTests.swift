// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

final class XtreamTitleTableTests: XCTestCase {
    private var directory: URL!

    override func setUp() { directory = .temporaryDirectory.appending(path: UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func title(_ id: String, _ name: String, sortName: String? = nil, year: Int? = nil, rating: Double? = nil,
                       added: Int = 0, categories: [String] = ["1"], isAdult: Bool = false) -> XtreamTitle {
        XtreamTitle(id: id, name: name, sortName: sortName ?? name, year: year, poster: nil, backdrop: "http://p/b.jpg", rating: rating,
                    added: added, categories: categories, container: "mkv", tmdb: nil, isAdult: isAdult)
    }

    private func table(_ titles: [XtreamTitle]) throws -> XtreamTitleTable {
        let file = directory.appending(path: "table")
        let categories = [XtreamCategory(id: "1", name: "Action"), XtreamCategory(id: "2", name: "Empty")]
        try XtreamTitleTable.write(XtreamShelf(titles: titles, categories: categories), readAt: .distantPast, to: file)
        return try XCTUnwrap(XtreamTitleTable(file: file))
    }

    func test_aTitleComesBackAsItWas() throws {
        let titles = [title("7", "Amélie", year: 2001, rating: 8.3, added: 1_700_000_000, categories: ["1", "9"]), title("x-8", "Été 🌞", isAdult: true)]
        let table = try table(titles)
        XCTAssertEqual((0..<table.count).map(table.title), titles)
        XCTAssertEqual(table.place(ofID: "x-8"), 1)
        XCTAssertNil(table.place(ofID: "8"))
        XCTAssertEqual(table.members, [[0, 1], []])
        XCTAssertEqual(table.adults, [1])
    }

    func test_namesSortWithoutCaseOrAccentsAndNumbersByValue() throws {
        let table = try table(["Rocky 10", "éclair", "rocky 2", "Zoo", "Eclipse"].enumerated().map { title("\($0)", $1) })
        XCTAssertEqual(table.sorted([0, 1, 2, 3, 4], by: .titleAsc).map { table.title($0).name }, ["éclair", "Eclipse", "rocky 2", "Rocky 10", "Zoo"])
        XCTAssertEqual(table.sorted([0, 2], by: .titleDesc), [0, 2])
    }

    func test_whatIsNotKnownComesLastBothWays() throws {
        let table = try table([title("a", "A"), title("b", "B", year: 1990, rating: 0), title("c", "C", year: 2020, rating: 7), title("d", "D")])
        XCTAssertEqual(table.sorted([0, 1, 2, 3], by: .releaseDateDesc), [2, 1, 0, 3])
        XCTAssertEqual(table.sorted([0, 1, 2, 3], by: .releaseDateAsc), [1, 2, 0, 3])
        XCTAssertEqual(table.sorted([0, 1, 2, 3], by: .ratingDesc), [2, 1, 0, 3])
    }

    /// The tag a panel puts in front can be searched, and does not count against the name.
    func test_searchRanksTheNameWithoutItsTag() throws {
        let table = try table([title("1", "The Dunes"), title("2", "FR - Dune", sortName: "Dune"), title("3", "Dune Part Two"), title("4", "Heat")])
        func found(_ text: String, except hidden: Int? = nil) -> [String] {
            table.search(SearchRank.normalized(text), limit: 10) { $0 != hidden }.map { table.title($0).id }
        }
        XCTAssertEqual(found("Dûne"), ["2", "1", "3"])
        XCTAssertEqual(found("two dune"), ["3"])
        XCTAssertEqual(found("fr dune"), ["2"])
        XCTAssertEqual(found("dune", except: 1), ["1", "3"])
    }

    func test_aCutOrForeignFileIsNone() throws {
        _ = try table([title("1", "Dune")])
        let file = directory.appending(path: "table")
        try Data(contentsOf: file).dropLast(3).write(to: file)
        XCTAssertNil(XtreamTitleTable(file: file))
        try Data("{}{}{}{}{}{}".utf8).write(to: file)
        XCTAssertNil(XtreamTitleTable(file: file))
    }

    /// The first launch after the update downloads nothing.
    func test_theOldFileIsRewritten() async throws {
        struct Saved: Encodable { let films, series: XtreamShelf, readAt: Date }
        let shelf = XtreamShelf(titles: [title("1", "Dune")], categories: [XtreamCategory(id: "1", name: "Action")])
        let json = try JSONEncoder().encode(Saved(films: shelf, series: XtreamShelf(), readAt: Date()))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try ((json as NSData).compressed(using: .lz4) as Data).write(to: directory.appending(path: "old"))
        let service = XtreamService(account: XtreamAccount(server: URL(string: "http://panel.invalid")!, username: "u", password: "p"))
        let catalog = XtreamCatalog(service: service, name: "old", sourceID: "xtream", directory: directory)
        try await catalog.load()
        let found = await catalog.search("dune", .films, limit: 5)
        XCTAssertEqual(found, shelf.titles)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appending(path: "old").path))
    }
}
