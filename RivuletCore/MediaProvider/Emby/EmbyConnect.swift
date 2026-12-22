// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

//
//  EmbyConnect.swift
//  Rivulet
//
//  Emby Connect: one emby.media account that lists the servers linked to it, so
//  nobody types an address. Two hosts take part: connect.emby.media checks the
//  password and hands out one access key per server, then the server itself trades
//  that key for an ordinary access token. From there the account is the same one a
//  username and password sign-in stores.
//  Reference: https://dev.emby.media/doc/restapi/Emby-Connect.html
//

import Foundation

enum EmbyConnectError: Error, Equatable {
    case invalidCredentials
    /// connect.emby.media did not answer, or not with what it documents.
    case serviceUnavailable
    case noServers
    /// Neither address Emby Connect lists for the server answers.
    case serverUnreachable
    /// The server answers but no longer accepts this Emby Connect user.
    case notLinked
}

/// A server linked to the signed-in Emby Connect user.
nonisolated struct EmbyConnectServer: Sendable, Equatable {
    let systemID: String
    let name: String
    let accessKey: String
    let connectUserID: String
    /// Where to try it, best first.
    let addresses: [URL]
}

@MainActor
enum EmbyConnect {
    /// Shorter than the default 60 s: away from home the local address never answers.
    nonisolated static let defaultTransport: EmbyClient.Transport = { request in
        var request = request
        request.timeoutInterval = 12
        return try await URLSession.shared.data(for: request)
    }

    private static let service = URL(string: "https://connect.emby.media/service")!

    /// Signs in to Emby Connect and lists its servers. Neither the password nor the Connect token is stored.
    static func servers(
        nameOrEmail: String, password: String,
        transport: @escaping EmbyClient.Transport = defaultTransport
    ) async throws -> [EmbyConnectServer] {
        // Emby's own web client sends a form here, not JSON.
        var signIn = URLRequest(url: service.appending(path: "user/authenticate"))
        signIn.httpMethod = "POST"
        signIn.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        signIn.httpBody = Data("nameOrEmail=\(formEncoded(nameOrEmail))&rawpw=\(formEncoded(password))".utf8)
        let user: Authentication = try await send(signIn, transport: transport)
        guard let userID = user.user?.id?.value ?? user.connectUserId?.value,
              let token = user.accessToken ?? user.connectAccessToken
        else { throw EmbyConnectError.serviceUnavailable }

        var list = URLRequest(url: service.appending(path: "servers")
            .appending(queryItems: [URLQueryItem(name: "userId", value: userID)]))
        list.setValue(token, forHTTPHeaderField: "X-Connect-UserToken")
        let linked: [Server] = try await send(list, transport: transport)
        let servers = linked.compactMap { $0.server(connectUserID: userID) }
        guard !servers.isEmpty else { throw EmbyConnectError.noServers }
        return servers
    }

    private static func send<T: Decodable>(_ request: URLRequest, transport: EmbyClient.Transport) async throws -> T {
        var request = request
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        // Required: the service answers 403 without it.
        request.setValue("\(PlexAPI.productName)/\(version)", forHTTPHeaderField: "X-Application")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data, response: URLResponse
        do {
            (data, response) = try await transport(request)
        } catch let error as URLError where error.code != .cancelled {
            throw EmbyConnectError.serviceUnavailable
        }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200...299: break
        // An unknown user is a 404 (measured).
        case 400, 401, 403, 404: throw EmbyConnectError.invalidCredentials
        default: throw EmbyConnectError.serviceUnavailable
        }
        guard let value = try? EmbyJSON.decoder().decode(T.self, from: data) else { throw EmbyConnectError.serviceUnavailable }
        return value
    }

    nonisolated static func formEncoded(_ text: String) -> String {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    static func failureMessage(for error: Error) -> String {
        switch error {
        case EmbyConnectError.invalidCredentials:
            return String(localized: "Emby Connect didn't accept that email and password.")
        case EmbyConnectError.serviceUnavailable:
            return String(localized: "Couldn't reach Emby Connect. Check your internet connection and try again.")
        case EmbyConnectError.noServers:
            return String(localized: "No server is linked to this Emby Connect account.")
        case EmbyConnectError.serverUnreachable:
            return String(localized: "Couldn't reach that server. Check that it's on and allows remote connections.")
        case EmbyConnectError.notLinked:
            return String(localized: "That server didn't accept your Emby Connect account. Ask its owner to link it again.")
        default:
            return EmbySession.failureMessage(for: error)
        }
    }

    // MARK: - Replies

    /// Emby documents `ConnectUserId` and `ConnectAccessToken`; its own client reads `User.Id` and `AccessToken`.
    private nonisolated struct Authentication: Decodable, Sendable {
        struct User: Decodable, Sendable { let id: EmbyID? }
        let user: User?
        let accessToken: String?
        let connectUserId: EmbyID?
        let connectAccessToken: String?
    }

    private nonisolated struct Server: Decodable, Sendable {
        let systemId: String?
        let name: String?
        let accessKey: String?
        let url: String?
        let localAddress: String?

        /// The remote address goes first: one address is stored, and only that one also works away from home.
        func server(connectUserID: String) -> EmbyConnectServer? {
            guard let systemId, !systemId.isEmpty, let accessKey, !accessKey.isEmpty else { return nil }
            var addresses: [URL] = []
            for text in [url, localAddress] {
                guard let text, let url = URL(string: text), url.host() != nil else { continue }
                let address = EmbySession.normalizedServerURL(url)
                if !addresses.contains(address) { addresses.append(address) }
            }
            return EmbyConnectServer(systemID: systemId, name: name ?? "Emby", accessKey: accessKey,
                                     connectUserID: connectUserID, addresses: addresses)
        }
    }
}

extension EmbySession {
    /// Signs in to a server from Emby Connect's list: finds an address that answers as that
    /// server, trades the access key for a token there, and stores the account as `signIn` does.
    static func signIn(
        connect server: EmbyConnectServer,
        transport: @escaping EmbyClient.Transport = EmbyConnect.defaultTransport
    ) async throws -> Account {
        // All at once, so a dead address costs one timeout and not one each.
        let probes = server.addresses.map { address in
            let client = EmbyClient(baseURL: address, token: nil, transport: transport)
            return (client, Task { try await checkedServer(client) })
        }
        defer { probes.forEach { $0.1.cancel() } }

        var failure: Error = EmbyConnectError.serverUnreachable
        for (client, probe) in probes {
            do {
                let info = try await probe.value
                // Another server can sit at the same private address on another network. It must not get the key.
                guard info.id == server.systemID else { continue }
                return try await signIn(connect: server, info: info, anonymous: client, transport: transport)
            } catch MediaProviderError.unreachable {
                continue
            } catch {
                try Task.checkCancellation()
                failure = error
            }
        }
        throw failure
    }

    private static func signIn(
        connect server: EmbyConnectServer, info: EmbyPublicSystemInfo, anonymous: EmbyClient,
        transport: @escaping EmbyClient.Transport
    ) async throws -> Account {
        let exchange: EmbyConnectExchange
        do {
            exchange = try await anonymous.exchangeConnectKey(server.accessKey, connectUserID: server.connectUserID)
        } catch MediaProviderError.unauthorized {
            throw EmbyConnectError.notLinked
        } catch MediaProviderError.notFound {
            throw EmbyConnectError.notLinked
        }
        guard let token = exchange.accessToken, let userID = exchange.localUserId?.value else {
            throw EmbyConnectError.notLinked
        }
        let client = EmbyClient(baseURL: anonymous.baseURL, token: token, transport: transport)
        // Also proves the new token works, and is the only source of the local user's name.
        let user: EmbyUser = try await client.get("Users/\(userID)")
        let account = Account(
            serverURL: anonymous.baseURL,
            serverID: server.systemID,
            serverName: info.serverName ?? server.name,
            userID: userID,
            userName: user.name ?? "",
            policy: Policy(user.policy)
        )
        try Task.checkCancellation()
        try await persist(account, token: token)
        return account
    }
}
