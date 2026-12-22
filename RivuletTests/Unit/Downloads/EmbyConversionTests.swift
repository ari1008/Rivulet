// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// Emby's conversion jobs, from its published API and its web app's own download flow.
@MainActor
final class EmbyConversionTests: XCTestCase {
    private let emby = FakeEmbyServer()
    private let movie = MediaItemRef(providerID: "emby:srv", itemID: "813")
    private let conversion = ServerConversion(jobID: "7", itemID: "71")

    private func provider() -> EmbyProvider {
        EmbyProvider(serverID: "srv", displayName: "Emby", userID: "u-emby", policy: EmbySession.Policy(),
                     client: EmbyClient(baseURL: EmbyBrowseFixtures.baseURL, token: "em-token", transport: emby.transport))
    }

    private func serve(items: String = "", options: String = #"{"Id":"original","IsOriginalQuality":true},{"Id":"custom"}"#) {
        emby.respond("/Sessions/Capabilities/Full", method: "POST", status: 204)
        emby.respond("/Sync/JobItems", body: #"{"Items":[\#(items)]}"#)
        emby.respond("/Sync/Options", body: #"{"QualityOptions":[\#(options)]}"#)
        emby.respond("/Sync/Jobs", method: "POST", body: #"{"Job":{"Id":7},"JobItems":[{"Id":71,"JobId":7,"ItemId":813,"Status":"Queued"}]}"#)
    }

    private func body(_ method: String, _ path: String) throws -> [String: Any] {
        let request = try XCTUnwrap(emby.requests(method, path).first)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
    }

    func test_start_asksForTheItemAtTheChosenSizeOnThisDevice() async throws {
        serve()
        let started = try await provider().startConversion(of: movie, kbps: 4000)
        XCTAssertEqual(started, conversion)
        XCTAssertEqual(try body("POST", "/Sessions/Capabilities/Full")["SupportsSync"] as? Bool, true)
        let job = try body("POST", "/Sync/Jobs")
        XCTAssertEqual(job["ItemIds"] as? [String], ["813"])
        XCTAssertEqual(job["Quality"] as? String, "custom")
        XCTAssertEqual(job["Bitrate"] as? Int, 4_000_000)
        XCTAssertEqual(job["TargetId"] as? String, provider().client.deviceID)
    }

    /// The server refuses a second job for one item, so a request whose answer was lost is taken over.
    func test_start_takesOverAJobAlreadyAskedFor() async throws {
        serve(items: #"{"Id":71,"JobId":7,"ItemId":813,"Status":"Converting"}"#)
        let started = try await provider().startConversion(of: movie, kbps: 4000)
        XCTAssertEqual(started, conversion)
        XCTAssertTrue(emby.requests("POST", "/Sync/Jobs").isEmpty)
    }

    func test_start_anAccountThatMayOnlyTakeOriginalsIsRefused() async {
        serve(options: #"{"Id":"original","IsOriginalQuality":true}"#)
        do {
            _ = try await provider().startConversion(of: movie, kbps: 4000)
            XCTFail("nothing converts")
        } catch MediaProviderError.unauthorized {
        } catch {
            XCTFail("\(error)")
        }
    }

    func test_status_followsTheItem() async throws {
        serve(items: #"{"Id":71,"JobId":7,"ItemId":813,"Status":"Converting","Progress":42.5}"#)
        let converting = try await provider().conversionStatus(conversion, of: movie)
        XCTAssertEqual(converting, .converting(progress: 42.5))
        emby.reset()
        serve(items: #"{"Id":71,"JobId":7,"ItemId":813,"Status":"Failed"}"#)
        let failed = try await provider().conversionStatus(conversion, of: movie)
        XCTAssertEqual(failed, .failed)
        emby.reset()
        serve()
        do {
            _ = try await provider().conversionStatus(conversion, of: movie)
            XCTFail("the item is gone")
        } catch MediaProviderError.notFound {
        } catch {
            XCTFail("\(error)")
        }
    }

    func test_ready_describesTheConvertedFileAndItsSubtitles() async throws {
        serve(items: """
        {"Id":71,"JobId":7,"ItemId":813,"Status":"ReadyToTransfer",
         "MediaSource":{"Id":"conv","Container":"mp4","RunTimeTicks":600000000,"MediaStreams":[
           {"Type":"Video","Index":0,"Codec":"h264","Width":1280,"Height":720},
           {"Type":"Audio","Index":1,"Codec":"aac","Language":"fre"},
           {"Type":"Subtitle","Index":2,"Codec":"srt","Language":"fre","IsExternal":true,"IsTextSubtitleStream":true},
           {"Type":"Subtitle","Index":3,"Codec":"srt","Language":"eng","IsExternal":true,"IsTextSubtitleStream":true}]},
         "AdditionalFiles":[{"Type":"Subtitles","Name":"a b.srt","Index":2}]}
        """)
        guard case .ready(let found?) = try await provider().conversionStatus(conversion, of: movie) else {
            return XCTFail("not ready")
        }
        XCTAssertEqual(found.videoTracks.first?.height, 720)
        XCTAssertEqual(found.subtitleTracks.count, 1, "a subtitle with no file is not offered")
        let url = try XCTUnwrap(found.subtitleTracks.first?.externalURL)
        XCTAssertEqual(url.path, "/Sync/JobItems/71/AdditionalFiles")
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "Name" }?.value, "a b.srt")
    }

    func test_theFileIsTheJobItemsAndRemovingDeletesTheJobOnly() async throws {
        XCTAssertEqual(provider().conversionSource(conversion).url.path, "/Sync/JobItems/71/File")
        emby.respond("/Sync/Jobs/7", method: "DELETE", status: 204)
        try await provider().removeConversion(jobID: "7")
        XCTAssertEqual(emby.requests.map { $0.httpMethod ?? "" }, ["DELETE"])
        XCTAssertEqual(emby.requests.first?.url?.path, "/Sync/Jobs/7")
    }
}
