// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import Network

/// The encrypted connection to a Cast device: messages out, messages in, and a heartbeat both ways.
@MainActor
final class CastChannel {
    /// This app's end of every conversation.
    static let sender = "sender-0"
    /// The device itself, as opposed to the player it opens.
    static let device = "receiver-0"
    private static let heartbeat: Duration = .seconds(5)
    /// Silence after which the device is taken for gone.
    private static let silenceLimit: TimeInterval = 20

    var onMessage: ((CastMessage) -> Void)?
    /// Called once, when an open connection ends without `close()`.
    var onLost: (() -> Void)?

    private let connection: NWConnection
    private var buffer = CastMessageBuffer()
    private var opening: CheckedContinuation<Void, Error>?
    private var heartbeatTask: Task<Void, Never>?
    private var lastHeard = Date()
    private var isOpen = false

    init(endpoint: NWEndpoint) {
        let tls = NWProtocolTLS.Options()
        // Every Cast device signs its own certificate, so there is no authority to check it against.
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, done in done(true) }, .main)
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 8
        connection = NWConnection(to: endpoint, using: NWParameters(tls: tls, tcp: tcp))
    }

    /// This device's address on the network it shares with the receiver, for what the receiver fetches from here.
    var localAddress: String? {
        guard case .hostPort(let host, _)? = connection.currentPath?.localEndpoint else { return nil }
        return switch host {
        case .ipv4(let address): "\(address)".components(separatedBy: "%")[0]
        case .ipv6(let address): address.isLinkLocal ? nil : "[\("\(address)".components(separatedBy: "%")[0])]"
        default: nil
        }
    }

    func open() async throws {
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in self?.changed(to: state) }
        }
        try await withCheckedThrowingContinuation { continuation in
            opening = continuation
            connection.start(queue: .main)
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                self?.finishOpening(.failure(CastError.unreachable))
            }
        }
        isOpen = true
        lastHeard = Date()
        receive()
        connect(to: Self.device)
        startHeartbeat()
    }

    /// Opens a conversation with the device or with the player it runs.
    func connect(to destination: String) {
        send(["type": "CONNECT", "origin": [String: Any]()], namespace: CastMessage.Namespace.connection, to: destination)
    }

    func send(_ payload: [String: Any], namespace: String, to destination: String) {
        guard let json = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: json, encoding: .utf8) else { return }
        let message = CastMessage(source: Self.sender, destination: destination, namespace: namespace, payload: text)
        connection.send(content: message.framed(), completion: .contentProcessed { _ in })
    }

    func close() {
        isOpen = false
        heartbeatTask?.cancel()
        finishOpening(.failure(CancellationError()))
        connection.cancel()
    }

    // MARK: - Connection

    private func changed(to state: NWConnection.State) {
        switch state {
        case .ready: finishOpening(.success(()))
        case .waiting, .failed:
            finishOpening(.failure(CastError.unreachable))
            lose()
        default: break
        }
    }

    private func finishOpening(_ result: Result<Void, Error>) {
        opening?.resume(with: result)
        opening = nil
    }

    private func lose() {
        guard isOpen else { return }
        close()
        onLost?()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            Task { @MainActor in self?.received(data, isOver: isComplete || error != nil) }
        }
    }

    private func received(_ data: Data?, isOver: Bool) {
        guard isOpen else { return }
        lastHeard = Date()
        do {
            for message in try buffer.append(data ?? Data()) { handle(message) }
        } catch {
            return lose()
        }
        isOver ? lose() : receive()
    }

    private func handle(_ message: CastMessage) {
        guard message.namespace == CastMessage.Namespace.heartbeat else {
            onMessage?(message)
            return
        }
        if message.payload.contains("PING") {
            send(["type": "PONG"], namespace: CastMessage.Namespace.heartbeat, to: message.source)
        }
    }

    private func startHeartbeat() {
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.heartbeat)
                guard let self, !Task.isCancelled else { return }
                if Date().timeIntervalSince(lastHeard) > Self.silenceLimit { return lose() }
                send(["type": "PING"], namespace: CastMessage.Namespace.heartbeat, to: Self.device)
            }
        }
    }
}
