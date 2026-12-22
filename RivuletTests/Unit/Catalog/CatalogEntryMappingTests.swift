// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// `catalogEntries` on each server: the fields asked for, and the credits and studios read back.
@MainActor
final class CatalogEntryMappingTests: XCTestCase {
    private let people = """
    "People":[{"Id":"7","Name":"Denis Villeneuve","Type":"Director","PrimaryImageTag":"t"},
              {"Id":"8","Name":"Zendaya","Type":"Actor","Role":"Chani"},
              {"Id":"9","Name":"Someone","Type":"Producer"}],
    "Studios":[{"Name":"Legendary Pictures","Id":"3"}]
    """

    private func assertCredits(_ entry: CatalogEntry?, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(entry?.credits.map(\.name), ["Denis Villeneuve", "Zendaya"], file: file, line: line)
        XCTAssertEqual(entry?.credits.map(\.job), [.director, .actor], file: file, line: line)
        XCTAssertNotNil(entry?.credits.first?.imageURL, file: file, line: line)
        XCTAssertNil(entry?.credits.last?.imageURL, file: file, line: line)
        XCTAssertEqual(entry?.studios, ["Legendary Pictures"], file: file, line: line)
    }

    func test_emby() async throws {
        let server = FakeEmbyServer()
        let uid = EmbyLiveFixtures.userID
        server.respond("/Users/\(uid)/Items", body: #"{"Items":[{"Id":"1","Name":"Dune","Type":"Movie",\#(people)}],"TotalRecordCount":2}"#)
        let provider = EmbyProvider(serverID: "srv", displayName: "Emby", userID: uid, policy: EmbySession.Policy(),
                                          client: EmbyClient(baseURL: EmbyBrowseFixtures.baseURL, token: "tok", transport: server.transport))
        let page = try await provider.catalogEntries(in: MediaLibrary(id: "3", providerID: "emby:srv", title: "Movies", kind: .movies),
                                                     page: Page(offset: 0, limit: 1))
        assertCredits(page.items.first)
        XCTAssertEqual(page.nextPage, Page(offset: 1, limit: 1))
        let query = URLComponents(url: try XCTUnwrap(server.requests.first?.url), resolvingAgainstBaseURL: false)?.queryItems
        let fields = query?.first { $0.name == "Fields" }?.value?.split(separator: ",") ?? []
        XCTAssertTrue(fields.contains("People") && fields.contains("Studios") && fields.contains("Genres"))
    }

    func test_jellyfin() {
        let dto = JellyfinFixtures.decode(#"{"Id":"1","Name":"Dune","Type":"Movie",\#(people)}"#, as: JFItem.self)
        assertCredits(JellyfinMediaMapper.catalogEntry(dto, providerID: "jellyfin:srv", baseURL: JellyfinFixtures.baseURL))
    }

    func test_plex_namesStandForPeople() throws {
        let json = #"{"ratingKey":"1","type":"movie","title":"Dune","studio":"Legendary","Role":[{"tag":"Zendaya"}],"Director":[{"tag":"Denis Villeneuve"}]}"#
        let meta = try JSONDecoder().decode(PlexMetadata.self, from: Data(json.utf8))
        let entry = PlexMediaMapper.catalogEntry(meta, providerID: "plex:a", serverURL: "http://plex.local", authToken: "t")
        XCTAssertEqual(entry.credits.map(\.id), ["Zendaya", "Denis Villeneuve"])
        XCTAssertEqual(entry.studios, ["Legendary"])
    }

    func test_capped_keepsTheFirstActorsAndEveryoneElse() {
        let actors = (0..<20).map { CatalogFixtures.credit("Actor \($0)") }
        let capped = CatalogCredit.capped(actors + [CatalogFixtures.credit("Director", .director)])
        XCTAssertEqual(capped.count, CatalogCredit.actorLimit + 1)
        XCTAssertEqual(capped.last?.job, .director)
    }
}
