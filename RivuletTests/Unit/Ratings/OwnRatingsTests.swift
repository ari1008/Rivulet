// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class OwnRatingsTests: XCTestCase {
    private let seerr = FakeSeerr()

    private func mdblist(_ status: Int, _ body: String) -> MDBListClient {
        MDBListClient(apiKey: "k") { request in
            (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    private var seerrClient: SeerrClient {
        SeerrClient(baseURL: URL(string: "http://seerr.local")!, credential: .apiKey("k"), transport: seerr.transport)
    }

    func test_mdblist_readsEverySourceItKnows() async throws {
        let ratings = try await mdblist(200, """
        {"title":"Heat","ratings":[{"source":"imdb","value":8.3},{"source":"tomatoes","value":84},{"source":"popcorn","value":94},
         {"source":"metacritic","value":null},{"source":"trakt","value":83},{"source":"letterboxd","value":4.2}]}
        """).ratings(type: "movie", tmdbID: "949")
        XCTAssertEqual(ratings.map(\.badgeText), ["84%", "94%", "8.3", "4.2"])
    }

    func test_seerr_answersWhenMDBListCannot() async {
        seerr.respond("GET /movie/949/ratingscombined", #"{"rt":{"criticsScore":84,"audienceScore":94},"imdb":{"criticsScore":8.3}}"#)
        seerr.respond("GET /tv/70523/ratings", #"{"title":"Dark","criticsScore":95}"#)
        let movie = await OwnRatings.ratings(type: "movie", tmdbID: "949", mdblist: mdblist(429, "{}"), seerr: seerrClient)
        XCTAssertEqual(movie.map(\.badgeText), ["84%", "94%", "8.3"])
        let show = await OwnRatings.ratings(type: "show", tmdbID: "70523", mdblist: nil, seerr: seerrClient)
        XCTAssertEqual(show.map(\.badgeText), ["95%"])
        let nothing = await OwnRatings.ratings(type: "movie", tmdbID: "1", mdblist: nil, seerr: nil)
        XCTAssertTrue(nothing.isEmpty)
    }

    func test_titlePage_keepsTheServersScoreOverAnother() throws {
        var detail = MediaItemDetail(item: JellyfinFixtures.mediaItem("m1"), tagline: nil, genres: [], studios: [], cast: [],
                        directors: [], writers: [], chapters: [], mediaSources: [], trailerURL: nil,
                        contentRating: nil, nextEpisode: nil, collections: [])
        detail.ratings = [try XCTUnwrap(MediaRating(8.4, source: .rottenTomatoes))]
        let more = [MediaRating(1, source: .rottenTomatoes), MediaRating(8.3, source: .imdb)].compactMap { $0 }
        XCTAssertEqual(detail.adding(ratings: more).ratings.map(\.badgeText), ["84%", "8.3"])
    }

    func test_wrongKey_isToldApartFromTheDailyLimit() async {
        for (status, expected) in [(401, MDBListError.wrongKey), (429, .limitReached), (502, .server(502))] {
            do {
                _ = try await mdblist(status, "{}").userName()
                XCTFail("expected \(expected)")
            } catch { XCTAssertEqual(error as? MDBListError, expected) }
        }
    }
}
