// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

//
//  EmbyConnectTests.swift
//  RivuletTests
//
//  Emby Connect sign-in: the server list from connect.emby.media, then the key
//  exchange on the server. Like EmbySessionTests these write the test host's real
//  Keychain and UserDefaults; an existing sign-in is set aside and put back.
//

import XCTest
@testable import Rivulet

@MainActor
final class EmbyConnectTests: XCTestCase {
    private let remoteServer = FakeEmbyServer()
    private let localServer = FakeEmbyServer()
    private let providerID = "emby:\(EmbyLiveFixtures.serverID)"
    private var existingAccount: Data?
    private var existingToken: String?

    override func setUp() async throws {
        try await super.setUp()
        existingAccount = UserDefaults.standard.data(forKey: EmbySession.accountKey)
        existingToken = CredentialRegistry.shared.token(for: .server(providerID: providerID))
        UserDefaults.standard.removeObject(forKey: EmbySession.accountKey)
    }

    override func tearDown() async throws {
        if EmbySession.account != nil { await EmbySession.signOut(transport: { _ in throw URLError(.timedOut) }) }
        await CredentialRegistry.shared.clearToken(for: .server(providerID: providerID))
        if let existingToken { try await CredentialRegistry.shared.setToken(existingToken, for: .server(providerID: providerID)) }
        if let existingAccount { UserDefaults.standard.set(existingAccount, forKey: EmbySession.accountKey) }
        MediaProviderRegistry.shared.populateFromCurrentAuth()
        try await super.tearDown()
    }

    // MARK: - The server list

    private nonisolated final class Recorder: @unchecked Sendable { var requests: [URLRequest] = [] }

    private func service(_ replies: [(Int, String)], recorder: Recorder = Recorder()) -> EmbyClient.Transport {
        { request in
            let (status, body) = replies[recorder.requests.count]
            recorder.requests.append(request)
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    private let list = #"[{"Id":"7","SystemId":"\#(EmbyLiveFixtures.serverID)","Name":"Home","AccessKey":"key","Url":"http://remote.example:8096","LocalAddress":"http://192.168.1.5:8096/"},{"Name":"No key"}]"#

    func test_servers_signsInAndListsRemoteAddressFirst() async throws {
        let recorder = Recorder()
        let servers = try await EmbyConnect.servers(
            nameOrEmail: "a+b@example.com", password: "p&w=é",
            transport: service([(200, #"{"AccessToken":"t","User":{"Id":"42","Name":"a"}}"#), (200, list)], recorder: recorder)
        )

        XCTAssertEqual(servers, [EmbyConnectServer(
            systemID: EmbyLiveFixtures.serverID, name: "Home", accessKey: "key", connectUserID: "42",
            addresses: [URL(string: "http://remote.example:8096")!, URL(string: "http://192.168.1.5:8096")!]
        )])
        XCTAssertEqual(recorder.requests[0].url?.absoluteString, "https://connect.emby.media/service/user/authenticate")
        XCTAssertEqual(recorder.requests[0].httpBody.map { String(decoding: $0, as: UTF8.self) },
                       "nameOrEmail=a%2Bb%40example.com&rawpw=p%26w%3D%C3%A9")
        XCTAssertEqual(recorder.requests[1].url?.absoluteString, "https://connect.emby.media/service/servers?userId=42")
        XCTAssertEqual(recorder.requests[1].value(forHTTPHeaderField: "X-Connect-UserToken"), "t")
        XCTAssertTrue(recorder.requests.allSatisfy { $0.value(forHTTPHeaderField: "X-Application")?.hasPrefix("Rivulet/") == true })
    }

    func test_servers_acceptsTheDocumentedReplyNames() async throws {
        let servers = try await EmbyConnect.servers(
            nameOrEmail: "a", password: "b",
            transport: service([(200, #"{"ConnectAccessToken":"t","ConnectUserId":42}"#), (200, list)])
        )
        XCTAssertEqual(servers.first?.connectUserID, "42")
    }

    func test_servers_failures() async {
        await assertServersThrow(.invalidCredentials, [(401, "")])
        await assertServersThrow(.invalidCredentials, [(404, "")])
        await assertServersThrow(.serviceUnavailable, [(503, "")])
        await assertServersThrow(.serviceUnavailable, [(200, "<html>")])
        await assertServersThrow(.noServers, [(200, #"{"AccessToken":"t","User":{"Id":"42"}}"#), (200, "[]")])
    }

    private func assertServersThrow(_ expected: EmbyConnectError, _ replies: [(Int, String)], line: UInt = #line) async {
        do {
            _ = try await EmbyConnect.servers(nameOrEmail: "a", password: "b", transport: service(replies))
            XCTFail("expected a throw", line: line)
        } catch { XCTAssertEqual(error as? EmbyConnectError, expected, line: line) }
    }

    // MARK: - The server

    private var server: EmbyConnectServer {
        EmbyConnectServer(systemID: EmbyLiveFixtures.serverID, name: "Home", accessKey: "key", connectUserID: "42",
                          addresses: [URL(string: "http://remote.example:8096")!, URL(string: "http://192.168.1.5:8096")!])
    }

    private var transport: EmbyClient.Transport {
        let remote = remoteServer.transport, local = localServer.transport
        return { try await $0.url?.host() == "remote.example" ? remote($0) : local($0) }
    }

    private func respond(_ fake: FakeEmbyServer, info: String = EmbyLiveFixtures.publicInfo4_10_2) {
        fake.respond("/System/Info/Public", body: info)
        fake.respond("/Connect/Exchange", query: ["ConnectUserId": "42"],
                     body: #"{"LocalUserId":"\#(EmbyLiveFixtures.userID)","AccessToken":"local-token"}"#)
        fake.respond("/Users/\(EmbyLiveFixtures.userID)", body: EmbyLiveFixtures.userAdmin4_10_2)
    }

    func test_signIn_exchangesTheKeyAndStoresTheAccount() async throws {
        respond(remoteServer)
        respond(localServer)

        let account = try await EmbySession.signIn(connect: server, transport: transport)

        XCTAssertEqual(account.serverURL.host(), "remote.example")
        XCTAssertEqual(account.providerID, providerID)
        XCTAssertEqual(account.userID, EmbyLiveFixtures.userID)
        XCTAssertFalse(account.userName.isEmpty)
        XCTAssertTrue(account.policy.isAdministrator)
        XCTAssertEqual(EmbySession.account, account)
        XCTAssertEqual(CredentialRegistry.shared.token(for: .server(providerID: providerID)), "local-token")
        XCTAssertNotNil(MediaProviderRegistry.shared.provider(for: providerID))
        XCTAssertEqual(remoteServer.requests("GET", "/Connect/Exchange").first?.value(forHTTPHeaderField: "X-Emby-Token"), "key")
        XCTAssertEqual(localServer.requests("GET", "/Connect/Exchange").count, 0)
        XCTAssertEqual(remoteServer.headerProblems, [])
    }

    func test_signIn_fallsBackToTheLocalAddress() async throws {
        respond(localServer)
        let account = try await EmbySession.signIn(connect: server, transport: transport)
        XCTAssertEqual(account.serverURL.host(), "192.168.1.5")
    }

    func test_signIn_neverSendsTheKeyToAnotherServer() async {
        respond(localServer, info: EmbyLiveFixtures.publicInfo4_9_5)
        await assertSignInThrows(.serverUnreachable)
        XCTAssertEqual(localServer.requests("GET", "/Connect/Exchange").count, 0)
    }

    func test_signIn_refusedKeyIsNotLinked() async {
        remoteServer.respond("/System/Info/Public", body: EmbyLiveFixtures.publicInfo4_10_2)
        remoteServer.respond("/Connect/Exchange", status: 401)
        await assertSignInThrows(.notLinked)
    }

    func test_signIn_noAddressAnswers() async {
        await assertSignInThrows(.serverUnreachable)
    }

    private func assertSignInThrows(_ expected: EmbyConnectError, line: UInt = #line) async {
        do {
            _ = try await EmbySession.signIn(connect: server, transport: transport)
            XCTFail("expected a throw", line: line)
        } catch { XCTAssertEqual(error as? EmbyConnectError, expected, line: line) }
        XCTAssertNil(EmbySession.account, "nothing persisted", line: line)
    }
}
