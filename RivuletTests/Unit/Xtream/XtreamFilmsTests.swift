// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// The replies of a panel's film and series requests, as panels really write them.
final class XtreamFilmsTests: XCTestCase {
    private func json(_ text: String) throws -> Any { try JSONSerialization.jsonObject(with: Data(text.utf8)) }

    func test_filmList_readsMixedTypesAndSkipsHeadersAndRepeats() throws {
        let titles = try json("""
        [{"stream_id":7,"name":"FR - Dune (2021)","stream_icon":"http://p/7.jpg","rating":"7.8","added":"1700000000",
          "category_id":"3","category_ids":[3,9],"container_extension":"mkv","tmdb":"438631"},
         {"stream_id":"8","name":"Heat","year":"1995","rating":8,"backdrop_path":["http://p/b.jpg"],"category_id":3},
         {"stream_id":9,"name":"##### FILMS #####"},
         {"stream_id":7,"name":"Again"},
         {"name":"No id"}]
        """)
        let shelf = XtreamService.shelf(.films, titles: titles, categories: try json(#"[{"category_id":3,"category_name":"Action"}]"#))
        XCTAssertEqual(shelf.titles.map(\.id), ["7", "8"])
        XCTAssertEqual(shelf.titles[0].name, "FR - Dune")
        XCTAssertEqual(shelf.titles[0].sortName, "Dune")
        XCTAssertEqual(shelf.titles[0].year, 2021)
        XCTAssertEqual(shelf.titles[0].categories, ["3", "9"])
        XCTAssertEqual(shelf.titles[0].tmdb, "438631")
        XCTAssertEqual(shelf.titles[1].year, 1995)
        XCTAssertEqual(shelf.titles[1].backdrop, "http://p/b.jpg")
        XCTAssertEqual(shelf.categories, [XtreamCategory(id: "3", name: "Action")])
    }

    func test_anEmptyCatalog_isEmptyHoweverItIsWritten() throws {
        for reply in ["[]", "{}"] {
            XCTAssertEqual(XtreamService.shelf(.series, titles: try json(reply), categories: nil), XtreamShelf())
        }
    }

    func test_names() {
        XCTAssertEqual(XtreamService.withoutTag("|FR| Dune"), "Dune")
        XCTAssertEqual(XtreamService.withoutTag("Up - Down"), "Up - Down")
        XCTAssertEqual(XtreamService.splitYear("Blade Runner (Final Cut)").title, "Blade Runner (Final Cut)")
        XCTAssertNil(XtreamService.splitYear("(2012)").year)
    }

    func test_filmDetails() throws {
        let film = XtreamService.film(from: try json("""
        {"info":{"plot":"Sand.","genre":"Sci-Fi, Drama / Epic","cast":"A, B","director":"C","duration":"02:35:00","bitrate":8000,
                 "releasedate":"2021-09-15","youtube_trailer":"abcdefghijk","video":{"codec_name":"hevc","width":3840,"height":1600}},
         "movie_data":{"stream_id":7,"container_extension":"mkv"}}
        """))
        XCTAssertEqual(film.about.genres, ["Sci-Fi", "Drama", "Epic"])
        XCTAssertEqual(film.about.cast, ["A", "B"])
        XCTAssertEqual(film.file, XtreamFile(container: "mkv", duration: 9300, bitrate: 8_000_000, videoCodec: "hevc", width: 3840, height: 1600))
        XCTAssertEqual(XtreamService.film(from: try json(#"{"info":[],"movie_data":[]}"#)), XtreamFilm(about: XtreamAbout(), file: XtreamFile()))
    }

    func test_seriesDetails_withSeasonsAsAnObjectOrAList() throws {
        let keyed = XtreamService.series(from: try json("""
        {"seasons":[{"season_number":1,"name":"Season 1","cover":"http://p/s1.jpg"},{"season_number":5,"name":"Season 5"}],
         "info":{"name":"Dark"},
         "episodes":{"2":[{"id":"21","episode_num":1,"title":"Dark - S02E01 - Beginnings","container_extension":"mp4","season":2}],
                     "1":[{"id":12,"episode_num":"2","title":"Dark S01E02"},{"id":11,"episode_num":1,"info":{"duration_secs":3000}}]}}
        """))
        XCTAssertEqual(keyed.episodes.map(\.id), ["11", "12", "21"])
        XCTAssertEqual(keyed.seasons.map(\.number), [1, 2], "a season with no episode is not listed")
        XCTAssertEqual(keyed.seasons[0].poster, "http://p/s1.jpg")
        XCTAssertEqual(keyed.episodes[0].file.duration, 3000)
        XCTAssertEqual(XtreamMapper.name(keyed.episodes[2], of: "Dark"), "Beginnings")
        XCTAssertEqual(XtreamMapper.name(keyed.episodes[1], of: "Dark"), "Episode 2")

        let listed = XtreamService.series(from: try json(#"{"info":[],"episodes":[[{"id":"1","episode_num":1,"season":1}],[{"id":"2","episode_num":1,"season":2}]]}"#))
        XCTAssertEqual(listed.episodes.map(\.season), [1, 2])
    }

    func test_fileAddresses_escapeTheLogin() {
        let service = XtreamService(account: XtreamAccount(server: URL(string: "http://panel.test:8080")!, username: "a/b", password: "p?w"))
        XCTAssertEqual(service.fileURL(.films, id: "7", container: "mkv").absoluteString, "http://panel.test:8080/movie/a%2Fb/p%3Fw/7.mkv")
        XCTAssertEqual(service.fileURL(.series, id: "21", container: nil).absoluteString, "http://panel.test:8080/series/a%2Fb/p%3Fw/21.mp4")
    }

    func test_itemIDs_readBack() {
        for id in [XtreamItemID.film("7"), .show("3"), .season(show: "3", number: 0), .episode(show: "3", id: "21")] {
            XCTAssertEqual(XtreamItemID(id.itemID), id)
        }
        XCTAssertNil(XtreamItemID("album:3"))
    }
}
