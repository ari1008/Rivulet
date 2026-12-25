// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

final class BoundedDownloadTests: XCTestCase {

    override func setUp() { MockURLProtocol.reset() }
    override func tearDown() { MockURLProtocol.reset() }

    private var config: URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return config
    }

    func test_bodyUnderTheLimit_arrivesWhole() async throws {
        let url = URL(string: "https://iptv.example/list.m3u")!
        MockURLProtocol.mockData(url: url, data: Data(repeating: 7, count: 1000))
        let (data, response) = try await BoundedDownload.data(for: URLRequest(url: url), limit: 4096, configuration: config)
        XCTAssertEqual(data.count, 1000)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }

    func test_bodyOverTheLimit_throwsInsteadOfBuffering() async {
        let url = URL(string: "https://iptv.example/huge.xml")!
        MockURLProtocol.mockData(url: url, data: Data(repeating: 7, count: 10_000))
        do {
            _ = try await BoundedDownload.data(for: URLRequest(url: url), limit: 4096, configuration: config)
            XCTFail("expected TooLarge")
        } catch {
            XCTAssertTrue(error is BoundedDownload.TooLarge, "\(error)")
        }
    }

    /// Past a few megabytes the body goes through a file; it must come back the same, sliced or not.
    func test_aBigBody_arrivesWhole() async throws {
        let url = URL(string: "https://iptv.example/big.xml")!
        let body = Data((0..<9_000_000).map { UInt8(truncatingIfNeeded: $0 / 7) })
        MockURLProtocol.mockData(url: url, data: body)
        let (data, _) = try await BoundedDownload.data(for: URLRequest(url: url), limit: 10_000_000, configuration: config)
        XCTAssertEqual(data, body)
        XCTAssertEqual(Data(data.dropFirst(5_000_000).prefix(10)), Data(body.dropFirst(5_000_000).prefix(10)))
    }

    func test_chunksOnBothSidesOfTheFile_stayInOrder() throws {
        var body = SpooledBody(), whole = Data()
        for size in [1, 3_000_000, 2_000_000, 5, 1_000_000] {
            let chunk = Data(repeating: UInt8(truncatingIfNeeded: size), count: size)
            whole += chunk
            try body.append(chunk)
        }
        XCTAssertEqual(try body.data(), whole)
    }
}
