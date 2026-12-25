// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import CryptoKit
import XCTest
@testable import Rivulet

@MainActor
final class MergedTitlesModelTests: XCTestCase {
    private let libraries = (0..<4).map { MediaLibrary(id: "\($0)", providerID: "emby:srv", title: "Films \($0)", kind: .movies) }
    private var directory: URL!
    private var files: SealedFiles {
        let key = SymmetricKey(data: Data(repeating: 7, count: 32))
        return SealedFiles(directory: directory, key: { key })
    }

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }

    /// What a fake server was asked, several libraries at a time.
    @MainActor
    private final class Server {
        var asked: [String] = []
        /// Libraries that never answer.
        var silent: Set<String> = []
        var isDown = false
        var count = 100

        func load(_ library: MediaLibrary) -> MergedTitlesModel.Load {
            { page in try await self.answer(library.id, page) }
        }

        private func answer(_ library: String, _ page: Page) async throws -> PagedResult<MediaItem> {
            asked.append("\(library)@\(page.offset)")
            XCTAssertLessThan(asked.count, 200, "asks for ever")
            if silent.contains(library) || asked.count >= 200 { try await Task.sleep(for: .seconds(3600)) }
            if isDown { throw MediaProviderError.unreachable }
            let titles = (0..<count).map { MergedTitlesModelTests.title("\(library)-\($0)", added: 10_000 - $0 * 10 - (Int(library) ?? 0)) }
            return PagedResult(items: Array(titles.dropFirst(page.offset).prefix(page.limit)), total: count, nextPage: nil)
        }
    }

    private nonisolated static func title(_ name: String, added: Int) -> MediaItem {
        var item = CatalogFixtures.entry(name).item
        item.addedAt = Date(timeIntervalSince1970: TimeInterval(added))
        return item
    }

    private func request(_ libraries: [MediaLibrary]? = nil, owner: String = "me", shield: Int = 0, revision: Int = 0) -> MergedTitlesModel.Request {
        MergedTitlesModel.Request(libraries: libraries ?? self.libraries, sort: .addedAtDesc, owner: owner, shield: shield, revision: revision)
    }

    private func until(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), what)
    }

    /// An optimized build once gave every answer to the first library, and asked the others for ever.
    func test_eachLibraryIsAskedOncePerPage() async {
        let server = Server(), model = MergedTitlesModel()
        model.show(request(), load: server.load)
        await model.refresh()
        XCTAssertEqual(model.titles.count, 60)
        XCTAssertEqual(model.titles.prefix(5).map(\.title), ["0-0", "1-0", "2-0", "3-0", "0-1"])
        XCTAssertEqual(Set(server.asked), ["0@0", "1@0", "2@0", "3@0"])
    }

    func test_scrollingGoesOnToTheEnd() async {
        let server = Server(), model = MergedTitlesModel()
        model.show(request(), load: server.load)
        for count in stride(from: 60, through: 400, by: 60) {
            await until("\(count) titles") { model.titles.count >= count }
            model.loadMore()
        }
        await until("all") { model.titles.count == 400 }
        XCTAssertEqual(model.titles.map(\.addedAt), model.titles.map(\.addedAt).sorted { $0! > $1! })
    }

    func test_aSilentLibraryLeavesTheOthers() async {
        let server = Server(), model = MergedTitlesModel(patience: .milliseconds(100))
        server.silent = ["2"]
        model.show(request(), load: server.load)
        await until("the others") { model.titles.count == 60 }
        XCTAssertFalse(model.titles.contains { $0.title.hasPrefix("2-") })
        // Past its patience the list goes on, to the end of the three others.
        for count in stride(from: 60, through: 300, by: 60) {
            await until("\(count) titles") { model.titles.count >= count }
            model.loadMore()
        }
        await until("all but one library") { model.titles.count == 300 }
    }

    func test_aLibraryAnsweringLateTakesItsPlace() async {
        let model = MergedTitlesModel(patience: .milliseconds(20)), server = Server()
        model.show(request(Array(libraries.prefix(2)))) { library in
            let load = server.load(library)
            return { page in
                if library.id == "1" { try await Task.sleep(for: .milliseconds(300)) }
                return try await load(page)
            }
        }
        await until("the first library") { model.titles.prefix(2).map(\.title) == ["0-0", "0-1"] }
        await until("both") { model.titles.prefix(3).map(\.title) == ["0-0", "1-0", "0-1"] }
    }

    func test_noWaitIsEndless() async {
        let server = Server(), model = MergedTitlesModel(patience: .milliseconds(100))
        server.silent = Set(libraries.map(\.id))
        model.show(request(), load: server.load)
        XCTAssertEqual(model.state, .loading)
        await until("a reason") { if case .failed = model.state { true } else { false } }
        // Trying again brings the titles.
        server.silent = []
        await model.refresh()
        XCTAssertEqual(model.state, .titles)
    }

    func test_aServerDownSaysSo_andAnEmptyOneToo() async {
        let server = Server(), model = MergedTitlesModel()
        server.isDown = true
        model.show(request(), load: server.load)
        await until("a reason") { model.state == .failed(MediaProviderError.unreachable.localizedDescription) }
        server.isDown = false
        server.count = 0
        await model.refresh()
        XCTAssertEqual(model.state, .empty)
        model.show(request([]), load: server.load)
        XCTAssertEqual(model.state, .empty)
    }

    func test_nothingShownIsTakenAwayWhileTheServerIsAskedAgain() async {
        let server = Server(), model = MergedTitlesModel()
        model.show(request(), load: server.load)
        await model.refresh()
        server.isDown = true
        // The same libraries, read again with other settings; then a title marked as watched.
        model.show(request(libraries.map { MediaLibrary(id: $0.id, providerID: $0.providerID, title: "Renamed", kind: $0.kind) }), load: server.load)
        model.show(request(revision: 1), load: server.load)
        XCTAssertEqual(model.titles.count, 60)
        await model.refresh()
        XCTAssertEqual(model.titles.count, 60)
        XCTAssertEqual(model.state, .titles)
    }

    func test_aLibraryHiddenTakesItsTitlesAlone() async {
        let server = Server(), model = MergedTitlesModel()
        model.show(request(), load: server.load)
        await model.refresh()
        server.silent = Set(libraries.map(\.id))
        model.show(request(Array(libraries.dropFirst())), load: server.load)
        XCTAssertEqual(model.titles.prefix(4).map(\.title), ["1-0", "2-0", "3-0", "1-1"])
        XCTAssertFalse(model.titles.contains { $0.libraryID == "0" })
    }

    func test_comingBackAsksNothing() async {
        let server = Server(), model = MergedTitlesModel()
        model.show(request(), load: server.load)
        await model.refresh()
        let asked = server.asked.count
        model.show(request(), load: server.load)
        XCTAssertEqual(server.asked.count, asked)
    }

    func test_nextLaunchStartsOnTheKeptList_forTheSamePersonOnly() async {
        let server = Server(), first = MergedTitlesModel(files: files)
        first.show(request(), load: server.load)
        // Its name is a digest; the file being written has another.
        await until("kept") { (try? FileManager.default.contentsOfDirectory(atPath: directory.path))?.contains { $0.count == 64 } == true }
        server.isDown = true
        let next = MergedTitlesModel(files: files)
        next.show(request(), load: server.load)
        XCTAssertEqual(next.titles.map(\.title), first.titles.map(\.title))
        for other in [request(owner: "someone else"), request(Array(libraries.prefix(3)))] {
            let model = MergedTitlesModel(files: files)
            model.show(other, load: server.load)
            XCTAssertEqual(model.titles, [])
        }
    }

    func test_theDevicesCopyCarriesTheListOn_untilTheServerSaysOtherwise() async {
        let server = Server(), model = MergedTitlesModel(), library = libraries[0]
        server.isDown = true
        let copy = (0..<200).map { Self.title("0-\($0)", added: 10_000 - $0 * 10) }
        model.show(request([library]), load: server.load, kept: { _ in copy })
        await until("the copy") { model.titles.count == 60 }
        model.loadMore()
        XCTAssertEqual(model.titles.count, 120)
        server.isDown = false
        await model.refresh()
        // The server has a hundred of them only.
        await until("the server's word") { model.titles.count == 100 }
    }
}
