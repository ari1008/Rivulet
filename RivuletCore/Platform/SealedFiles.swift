// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import CryptoKit
import Foundation

/// Values kept in a folder of Caches, packed and encrypted with a key from the Keychain: what they hold (stream and
/// picture addresses) can carry an account's password or token. Anything unreadable reads as nothing saved.
nonisolated struct SealedFiles: Sendable {
    let directory: URL
    /// Nil when there is no key: then nothing is saved.
    let key: @Sendable () -> SymmetricKey?

    func read<Value: Decodable>(_ type: Value.Type, _ name: String) -> Value? {
        guard let sealed = try? Data(contentsOf: file(name)), let key = key(),
              let box = try? AES.GCM.SealedBox(combined: sealed),
              let packed = try? AES.GCM.open(box, using: key) else { return nil }
        return Self.unpack(type, packed)
    }

    func write(_ value: some Encodable, _ name: String) {
        guard let key = key(), let packed = Self.pack(value),
              let sealed = try? AES.GCM.seal(packed, using: key).combined else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? sealed.write(to: file(name), options: .atomic)
    }

    func clear() { try? FileManager.default.removeItem(at: directory) }

    static func unpack<Value: Decodable>(_ type: Value.Type, _ packed: Data) -> Value? {
        guard let json = try? (packed as NSData).decompressed(using: .lz4) else { return nil }
        return try? JSONDecoder().decode(type, from: json as Data)
    }

    static func pack(_ value: some Encodable) -> Data? {
        guard let json = try? JSONEncoder().encode(value) else { return nil }
        return try? (json as NSData).compressed(using: .lz4) as Data
    }

    /// The Keychain's key of that name, made on first use. Nil when the Keychain won't keep it.
    static func keychainKey(_ name: String) -> SymmetricKey? {
        if let saved = KeychainHelper.get(name).flatMap({ Data(base64Encoded: $0) }), saved.count == 32 {
            return SymmetricKey(data: saved)
        }
        let key = SymmetricKey(size: .bits256)
        let text = key.withUnsafeBytes { Data($0).base64EncodedString() }
        return KeychainHelper.set(text, forKey: name) ? key : nil
    }

    private func file(_ name: String) -> URL { directory.appending(path: name) }
}
