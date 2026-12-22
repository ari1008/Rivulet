// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import Network

/// The few parts of HTTP a TV needs to fetch a playlist and its segments from this device.
nonisolated final class CastHTTPServer: @unchecked Sendable {
    struct Response: Sendable {
        var status = 200
        var contentType = "text/plain"
        var body = Data()

        static let notFound = Response(status: 404)
        static let badGateway = Response(status: 502)
    }

    typealias Handler = @Sendable (_ path: String) async -> Response

    private static let headerEnd = Data("\r\n\r\n".utf8)
    private static let headerLimit = 16_384

    private let listener: NWListener
    private let handler: Handler
    private let queue = DispatchQueue(label: "com.rivulet.cast-http")

    init(handler: @escaping Handler) throws {
        listener = try NWListener(using: .tcp)
        self.handler = handler
    }

    deinit { listener.cancel() }

    /// Listens on a free port and returns it.
    func start() async throws -> UInt16 {
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        return try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready: continuation.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error): continuation.resume(throwing: error)
                case .cancelled: continuation.resume(throwing: CancellationError())
                default: return
                }
                // One answer only: a later state must not resume again.
                listener.stateUpdateHandler = nil
            }
            listener.start(queue: queue)
        }
    }

    func stop() { listener.cancel() }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(connection, head: Data())
    }

    private func read(_ connection: NWConnection, head: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8_192) { [weak self] data, _, isComplete, error in
            guard let self, let data, error == nil else { return connection.cancel() }
            var head = head + data
            guard let end = head.range(of: Self.headerEnd) else {
                guard !isComplete, head.count < Self.headerLimit else { return connection.cancel() }
                return read(connection, head: head)
            }
            head.removeSubrange(end.lowerBound...)
            answer(String(decoding: head, as: UTF8.self), on: connection)
        }
    }

    private func answer(_ head: String, on connection: NWConnection) {
        let request = head.prefix { $0 != "\r\n" && $0 != "\n" }.split(separator: " ")
        guard request.count >= 2 else { return connection.cancel() }
        let method = request[0], path = String(request[1])
        Task {
            // The TV's player is a web page: it asks for permission before fetching from another address.
            let response = method == "OPTIONS" ? Response(status: 204) : await handler(path)
            var data = Data(Self.header(for: response).utf8)
            if method != "HEAD" { data.append(response.body) }
            connection.send(content: data, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    private static func header(for response: Response) -> String {
        let reasons = [200: "OK", 204: "No Content", 404: "Not Found", 502: "Bad Gateway"]
        return [
            "HTTP/1.1 \(response.status) \(reasons[response.status] ?? "Error")",
            "Content-Type: \(response.contentType)",
            "Content-Length: \(response.body.count)",
            "Access-Control-Allow-Origin: *",
            "Access-Control-Allow-Headers: *",
            "Access-Control-Allow-Private-Network: true",
            "Cache-Control: no-store",
            "Connection: close",
        ].joined(separator: "\r\n") + "\r\n\r\n"
    }
}
