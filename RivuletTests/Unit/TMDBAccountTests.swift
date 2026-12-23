// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Synchronization
import XCTest
@testable import Rivulet

@MainActor
final class TMDBAccountTests: XCTestCase {
    private let hex = "0123456789abcdef0123456789abcdef"
    private var saved: String?

    override func setUp() async throws {
        saved = KeychainHelper.get(TMDBAccount.keychainKey)
        KeychainHelper.delete(TMDBAccount.keychainKey)
    }

    override func tearDown() async throws {
        if let saved { KeychainHelper.set(saved, forKey: TMDBAccount.keychainKey) } else { KeychainHelper.delete(TMDBAccount.keychainKey) }
        TMDBCredential.setTyped(saved.flatMap(TMDBCredential.init))
    }

    private func account(_ status: Int) -> TMDBAccount {
        TMDBAccount { request in
            XCTAssertEqual(request.url?.path(), "/3/authentication")
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    func test_connect_servesTheNextRequest_andTheNextLaunch() async throws {
        let account = account(200)
        XCTAssertFalse(account.hasKey)
        XCTAssertEqual(TMDBCredential.current, TMDBCredential.bundled)

        let changed = expectation(forNotification: .tmdbKeyChanged, object: nil)
        try await account.connect(" \(hex)\n")
        await fulfillment(of: [changed], timeout: 2)
        XCTAssertTrue(account.hasKey)
        XCTAssertEqual(TMDBCredential.current, .apiKey(hex))

        TMDBCredential.setTyped(nil)
        XCTAssertTrue(self.account(200).hasKey)
        XCTAssertEqual(TMDBCredential.current, .apiKey(hex))

        await account.disconnect()
        XCTAssertNil(KeychainHelper.get(TMDBAccount.keychainKey))
        XCTAssertEqual(TMDBCredential.current, TMDBCredential.bundled)
    }

    func test_aRefusedKeyIsNotSaved() async {
        for (text, status, expected) in [(hex, 401, TMDBKeyError.wrongKey), (hex, 503, .server(503)), ("not a key", 200, .wrongKey)] {
            let account = account(status)
            do {
                try await account.connect(text)
                XCTFail("\(status) must throw")
            } catch {
                XCTAssertEqual(error as? TMDBKeyError, expected)
            }
            XCTAssertFalse(account.hasKey)
            XCTAssertNil(KeychainHelper.get(TMDBAccount.keychainKey))
        }
    }

    func test_theKeyTravelsThroughICloud() async {
        func entry(_ key: String) -> SyncedAccounts.Entry {
            .init(id: "tmdb", kind: "tmdb", identity: nil, updatedAt: Date(), deleted: false, body: SyncBodies.encode(["key": key]))
        }
        let account = account(200)
        let kind = SyncedAccountKind.tmdb(account)
        let nothing = await kind.export()
        XCTAssertTrue(nothing.isEmpty, "the built-in key never leaves the device")

        let adopted = await kind.adopt(entry(hex))
        XCTAssertEqual(adopted, .adopted)
        XCTAssertEqual(TMDBCredential.current, .apiKey(hex))
        let exports = await kind.export()
        XCTAssertEqual(exports.map(\.body), [entry(hex).body])

        await kind.remove(entry(hex))
        XCTAssertFalse(account.hasKey)
        XCTAssertNil(KeychainHelper.get(TMDBAccount.keychainKey))
    }

    func test_aKeyFromICloudReplacesTheOneHereOnlyIfItWorks() async throws {
        try await account(200).connect(hex)
        for (status, expected) in [(401, AdoptOutcome.refused), (503, .unavailable)] {
            let account = account(status)
            let outcome = await account.adopt(String(hex.reversed()))
            XCTAssertEqual(outcome, expected)
            XCTAssertEqual(account.savedKey, hex)
        }
    }

    /// An API key rides the query, which a URL cache would write to disk.
    func test_sessionKeepsNoURLCache() {
        XCTAssertNil(TMDBTransport.makeSession().configuration.urlCache)
    }

    func test_guide_asksAndAnswersOnlyWithAKey() async {
        let hasKey = Mutex(false), asked = Mutex(0)
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let guide = StreamingGuide(file: file, available: { hasKey.withLock { $0 } }) { _ in
            asked.withLock { $0 += 1 }
            return [.netflix]
        }
        let title = StreamingGuide.Title(type: .movie, id: 426426)
        guide.update([title]) {}
        await guide.waitForUpdate()
        XCTAssertEqual(asked.withLock { $0 }, 0)

        hasKey.withLock { $0 = true }
        guide.update([title]) {}
        await guide.waitForUpdate()
        let known = await guide.platforms()
        XCTAssertEqual(known, [title.key: [.netflix]])

        hasKey.withLock { $0 = false }
        let hidden = await guide.platforms()
        XCTAssertTrue(hidden.isEmpty)
    }
}
