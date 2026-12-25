// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import CommonCrypto
import Foundation

/// The digits asked before entering someone's profile. Only their print is kept, as it travels with the people through
/// iCloud. It keeps a profile apart at home; it does not protect a device in a stranger's hands.
nonisolated struct ViewerCode: Codable, Hashable, Sendable {
    static let length = 4

    let salt: Data
    let print: Data

    /// Nil unless `digits` is a code.
    init?(_ digits: String) {
        guard Self.isValid(digits) else { return nil }
        let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        guard let print = Self.print(of: digits, salt: salt) else { return nil }
        self.salt = salt
        self.print = print
    }

    func matches(_ digits: String) -> Bool { Self.isValid(digits) && Self.print(of: digits, salt: salt) == print }

    static func isValid(_ digits: String) -> Bool {
        digits.count == length && digits.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Slow on purpose: about a tenth of a second.
    private static func print(of digits: String, salt: Data) -> Data? {
        var key = Data(count: 32)
        let status = key.withUnsafeMutableBytes { key in
            salt.withUnsafeBytes { salt in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), digits, digits.utf8.count,
                                     salt.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                     CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 200_000,
                                     key.bindMemory(to: UInt8.self).baseAddress, key.count)
            }
        }
        return status == kCCSuccess ? key : nil
    }
}
