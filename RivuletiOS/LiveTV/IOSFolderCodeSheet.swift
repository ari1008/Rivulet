// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// What the code is asked for.
enum IOSFolderCodeRequest: Identifiable {
    /// Locks a first folder with a new code.
    case create(ChannelFolder)
    case open(ChannelFolder)
    case change

    var id: String {
        switch self {
        case .create: "create"
        case .open: "open"
        case .change: "change"
        }
    }
}

/// Asks for the code of the locked folders, or for a new one.
struct IOSFolderCodeSheet: View {
    let request: IOSFolderCodeRequest
    /// The folder is open.
    let onOpen: (ChannelFolder) -> Void

    var body: some View {
        let store = FolderLockStore.shared
        switch request {
        case .open(let folder):
            IOSCodeSheet(title: folder.title) { code in
                let problem = store.open(with: code).problem
                if problem == nil { onOpen(folder) }
                return problem
            }
        case .create(let folder):
            IOSCodeSheet(title: folder.title, newCodeNote: note) { store.lock(folder, newCode: $0) ? nil : .notSaved }
        case .change:
            IOSCodeSheet(title: String(localized: "Change Code"), newCodeNote: note) { store.changeCode(to: $0) ? nil : .notSaved }
        }
    }

    private var note: String {
        String(localized: "4 to 8 digits. The code opens every locked folder on this device. If you forget it, remove the Live TV source and add it again.")
    }
}
