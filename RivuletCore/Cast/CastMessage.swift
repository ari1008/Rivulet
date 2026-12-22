// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// One message of the Google Cast protocol: a small protobuf with a JSON payload, sent after its own
/// length. Only the text form is used; receivers send nothing else to a remote control.
nonisolated struct CastMessage: Equatable, Sendable {
    enum Namespace {
        static let connection = "urn:x-cast:com.google.cast.tp.connection"
        static let heartbeat = "urn:x-cast:com.google.cast.tp.heartbeat"
        static let receiver = "urn:x-cast:com.google.cast.receiver"
        static let media = "urn:x-cast:com.google.cast.media"
    }

    var source: String
    var destination: String
    var namespace: String
    var payload: String

    /// The protobuf field numbers of `CastMessage`.
    private enum Field {
        static let version = 1, source = 2, destination = 3, namespace = 4, payloadType = 5, payload = 6
    }

    /// The message behind its big-endian length.
    func framed() -> Data {
        var body = Data()
        // Protocol version 0 and payload type 0 (text) are required fields, so they are written although zero.
        body.append(contentsOf: [UInt8(Field.version << 3), 0])
        Self.append(source, field: Field.source, to: &body)
        Self.append(destination, field: Field.destination, to: &body)
        Self.append(namespace, field: Field.namespace, to: &body)
        body.append(contentsOf: [UInt8(Field.payloadType << 3), 0])
        Self.append(payload, field: Field.payload, to: &body)
        return withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) } + body
    }

    init(source: String, destination: String, namespace: String, payload: String) {
        self.source = source
        self.destination = destination
        self.namespace = namespace
        self.payload = payload
    }

    /// Reads a message without its length. Nil when it is cut short or carries no text.
    init?(body: Data) {
        var texts: [Int: String] = [:]
        var reader = ProtobufReader(body)
        while !reader.isAtEnd {
            guard let key = reader.varint() else { return nil }
            let field = Int(key >> 3)
            switch key & 7 {
            case 0:
                guard reader.varint() != nil else { return nil }
            case 2:
                guard let length = reader.varint(), let bytes = reader.bytes(length) else { return nil }
                texts[field] = String(data: bytes, encoding: .utf8)
            default:
                return nil
            }
        }
        guard let source = texts[Field.source], let destination = texts[Field.destination],
              let namespace = texts[Field.namespace], let payload = texts[Field.payload] else { return nil }
        self.init(source: source, destination: destination, namespace: namespace, payload: payload)
    }

    private static func append(_ text: String, field: Int, to data: inout Data) {
        let bytes = Data(text.utf8)
        data.append(UInt8(field << 3 | 2))
        var length = bytes.count
        while length >= 0x80 {
            data.append(UInt8(length & 0x7F | 0x80))
            length >>= 7
        }
        data.append(UInt8(length))
        data.append(bytes)
    }
}

nonisolated private struct ProtobufReader {
    private var rest: Data

    init(_ data: Data) { rest = data }

    var isAtEnd: Bool { rest.isEmpty }

    mutating func varint() -> UInt64? {
        var value: UInt64 = 0
        for shift in stride(from: UInt64(0), to: 64, by: 7) {
            guard let byte = rest.popFirst() else { return nil }
            value |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return value }
        }
        return nil
    }

    mutating func bytes(_ count: UInt64) -> Data? {
        guard count <= UInt64(rest.count) else { return nil }
        defer { rest = rest.dropFirst(Int(count)) }
        return Data(rest.prefix(Int(count)))
    }
}

/// Cuts the bytes a receiver sends into messages.
nonisolated struct CastMessageBuffer {
    /// Larger than any status a receiver sends; past it the stream is not Cast.
    static let limit = 1 << 20

    private var pending = Data()

    /// The messages `data` completes. Throws when the stream can't be Cast.
    mutating func append(_ data: Data) throws -> [CastMessage] {
        pending.append(data)
        var messages: [CastMessage] = []
        while pending.count >= 4 {
            let length = pending.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            guard length <= Self.limit else { throw CastError.unexpectedAnswer }
            guard pending.count >= 4 + length else { break }
            let body = Data(pending.dropFirst(4).prefix(length))
            pending = Data(pending.dropFirst(4 + length))
            if let message = CastMessage(body: body) { messages.append(message) }
        }
        return messages
    }
}
