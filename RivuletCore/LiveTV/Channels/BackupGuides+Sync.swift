// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import CryptoKit
import Foundation

extension BackupGuideList {
    private nonisolated static let syncKind = "guide"

    /// From a hash of the address, which can hold a password.
    nonisolated static func syncID(for guide: BackupGuide) -> String {
        syncKind + ":" + SHA256.hash(data: Data(guide.id.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// The vault kind for this list. `changed` runs once a guide came or went.
    func syncKind(changed: @escaping @MainActor () -> Void) -> SyncedAccountKind {
        SyncedAccountKind(
            kind: Self.syncKind, updatesInPlace: true,
            export: { [self] in
                guides.map { AccountExport(id: Self.syncID(for: $0), kind: Self.syncKind, identity: nil, body: SyncBodies.encode($0)) }
            },
            adopt: { [self] entry in
                guard let guide = SyncBodies.decode(BackupGuide.self, entry.body), Self.syncID(for: guide) == entry.id else { return .refused }
                add(guide)
                changed()
                return .adopted
            },
            remove: { [self] entry in
                guard let guide = guides.first(where: { Self.syncID(for: $0) == entry.id }) else { return }
                remove(guide)
                changed()
            })
    }
}

extension SyncedAccountKind {
    static var guide: SyncedAccountKind {
        // Not awaited: reading a guide can take a minute, and the other accounts wait for this one.
        BackupGuideList.shared.syncKind { Task { await LiveTVDataStore.shared.reloadBackupGuides() } }
    }
}
