// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// One of the people sharing the app. What is optional was added later: nil is how it was before.
nonisolated struct Viewer: Codable, Hashable, Identifiable, Sendable {
    /// Short: iCloud limits the length of the keys it ends up in.
    let id: String
    var name: String
    /// A small JPEG, light enough for iCloud's key-value store.
    var photo: Data?
    var code: ViewerCode?
    /// Their user on each media server, by `MediaProviderKind`. Without one they share the first person's.
    var serverUsers: [String: String]?
    /// A child's age: they see the films and shows rated for it, and no settings. Nil for everyone else.
    var childAge: Int?
    /// Whether the home's Live TV and IPTV are theirs too. Nil for who was here before the question: yes.
    var watchesLiveTV: Bool?

    static let firstID = "first"
    /// The person whose device this is: they set up the servers and the other people.
    var isFirst: Bool { id == Self.firstID }
    var isChild: Bool { childAge != nil && !isFirst }
    var seesLiveTV: Bool { isFirst || watchesLiveTV ?? true }
    /// A number of their own, the same on every device and at every launch, which `hashValue` is not.
    var colorSeed: Int { isFirst ? 0 : Int(id.utf8.reduce(0) { ($0 &* 31) &+ UInt32($1) }) }
    /// What follows their keys.
    var suffix: String? { isFirst ? nil : id }
}
