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

/// Asks for the code of the locked folders, or for a new one, typed twice.
struct IOSFolderCodeSheet: View {
    let request: IOSFolderCodeRequest
    /// The folder is open.
    let onOpen: (ChannelFolder) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var repeated = ""
    @State private var problem: String?
    @FocusState private var isTyping: Bool

    private var isOpening: Bool { if case .open = request { true } else { false } }
    private var canConfirm: Bool { FolderLockStore.isValid(code) && (isOpening || code == repeated) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field("Code", text: $code).focused($isTyping)
                    if !isOpening { field("Repeat the Code", text: $repeated) }
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if let problem { Text(problem).foregroundStyle(.red) }
                        if !isOpening {
                            Text("4 to 8 digits. The code opens every locked folder on this device. If you forget it, remove the Live TV source and add it again.")
                        }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isOpening ? "Open" : "Save", action: confirm).disabled(!canConfirm)
                }
            }
            .onAppear { isTyping = true }
        }
        .presentationDetents([.medium])
    }

    private var title: String {
        switch request {
        case .create(let folder), .open(let folder): folder.title
        case .change: String(localized: "Change Code")
        }
    }

    private func field(_ title: LocalizedStringKey, text: Binding<String>) -> some View {
        SecureField(title, text: text)
            .keyboardType(.numberPad)
            // Not a password to offer to the password manager.
            .textContentType(.oneTimeCode)
            .onChange(of: text.wrappedValue) { problem = nil }
    }

    private func confirm() {
        let store = FolderLockStore.shared
        switch request {
        case .open(let folder):
            switch store.open(with: code) {
            case .opened: dismiss(); onOpen(folder)
            case .wrongCode: fail(String(localized: "Wrong code."))
            case .tooSoon(let date): fail(String(localized: "Too many wrong codes. Try again at \(date.formatted(date: .omitted, time: .standard))."))
            }
        case .create(let folder): finish(store.lock(folder, newCode: code))
        case .change: finish(store.changeCode(to: code))
        }
    }

    private func finish(_ isSaved: Bool) {
        if isSaved { dismiss() } else { fail(String(localized: "The code couldn't be saved.")) }
    }

    private func fail(_ text: String) {
        code = ""
        repeated = ""
        // After the fields' own change, which clears it.
        Task { problem = text }
    }
}
