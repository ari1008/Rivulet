// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The digits a lock asks for, kept on this device, and the wait after too many wrong ones.
@MainActor
final class LockCode {
    nonisolated static let length = 4...8

    enum Attempt: Equatable {
        case opened
        case wrongCode
        /// Too many wrong codes: none is read before then.
        case tooSoon(until: Date)
    }

    /// Where the code is kept. The Keychain, but for tests.
    struct Vault {
        var read: () -> String?
        /// False when it could not be saved; nil forgets the code.
        var write: (String?) -> Bool

        static func keychain(_ key: String) -> Vault {
            Vault(read: { KeychainHelper.get(key) },
                  write: { code in code.map { KeychainHelper.set($0, forKey: key) } ?? KeychainHelper.delete(key) })
        }
    }

    private let vault: Vault
    private var wrongCodes = 0
    private var waitsUntil = Date.distantPast
    private static let freeTries = 5
    private static let wait: TimeInterval = 60

    init(_ vault: Vault) { self.vault = vault }

    var isChosen: Bool { vault.read() != nil }

    nonisolated static func isValid(_ code: String) -> Bool {
        length.contains(code.count) && code.allSatisfy { $0.isASCII && $0.isNumber }
    }

    func choose(_ code: String) -> Bool { Self.isValid(code) && vault.write(code) }
    func forget() { _ = vault.write(nil) }

    func attempt(_ code: String, now: Date) -> Attempt {
        guard now >= waitsUntil else { return .tooSoon(until: waitsUntil) }
        guard code == vault.read() else {
            wrongCodes += 1
            guard wrongCodes >= Self.freeTries else { return .wrongCode }
            waitsUntil = now.addingTimeInterval(Self.wait)
            return .tooSoon(until: waitsUntil)
        }
        wrongCodes = 0
        return .opened
    }
}
